#!/usr/bin/env bash
# Validation for every scenario, without a cluster. Needs helm, kustomize,
# python3 with PyYAML, openssl, curl and podman; the fleet CLI is optional.
#
#   validation/validate.sh            # everything
#   validation/validate.sh render     # helm template, kustomize build, fleet apply
#   validation/validate.sh dex        # dex serve, discovery and logins in podman
#
# Set KUBE_CONTEXT to also run `kubectl apply --dry-run=client` on the plain
# manifests; that only reads API discovery from the cluster.
#
# Every secret the containers see is random and generated for this run, except
# the password of the test user in fake-rancher.yaml, which is Dex's example.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(mktemp -d)
CONTAINERS="fake-rancher dex-under-test dex-chained"
cleanup() { podman rm -f $CONTAINERS >/dev/null 2>&1 || true; rm -rf "$WORK"; }
trap cleanup EXIT

DEX_CHART_VERSION=0.26.0
DEX_IMAGE=ghcr.io/dexidp/dex:v2.46.1-distroless@sha256:db30f7d5bcc837e8b903209a3783c751f38f480309833ec906010918ff6c4002
NEUVECTOR_CHART=oci://registry.suse.com/rancher/catalog/neuvector
NEUVECTOR_CHART_VERSION=110.0.5+up2.12.0
OPENEVEREST_CHART_VERSION=1.18.0
EPINIO_CHART_VERSION=1.14.5
# The Dex image Epinio's chart 1.14.5 deploys.
EPINIO_DEX_IMAGE=ghcr.io/epinio/dex:v2.45.1-epinio-pkce@sha256:ca1cab96ead8d0779e1a75095b0a60f4ffc81c3aefc49027b288adee6f01133f

S="$ROOT/scenarios"
Y() { python3 -I "$ROOT/validation/yamltool.py" "$@"; }
pass() { printf 'PASS  %s\n' "$*"; }
fail() { printf 'FAIL  %s\n' "$*"; exit 1; }
rel() { printf '%s' "${1#"$ROOT"/}"; }

DEX_VALUES=(
  "$S/01-deploy-from-rancher-apps/values.yaml"
  "$S/02-deploy-with-fleet/dex/values.yaml"
  "$S/03-rancher-upstream-with-pkce/values.yaml"
  "$S/04-neuvector/dex/values.yaml"
  "$S/05-openeverest/dex-values.yaml"
  "$S/06-shared-dex/dex-values.yaml"
  "$S/07-google-workspace/dex-values.yaml"
)

rendered() { # rendered <values file> -> path of its helm template output
  printf '%s/rendered-%s.yaml' "$WORK" "$(rel "$1" | tr '/' '_')"
}

post_render() { # post_render <manifests> <kustomization dir> <out>
  local d="$WORK/kustomize-$RANDOM"
  mkdir -p "$d"
  cp "$2/kustomization.yaml" "$d/"
  cp "$1" "$d/fleet-manifests.yaml"
  Y prepend-resource "$d/kustomization.yaml" fleet-manifests.yaml
  kustomize build "$d" > "$3"
}

render() {
  echo "== helm template: Dex chart $DEX_CHART_VERSION with each scenario's values"
  for v in "${DEX_VALUES[@]}"; do
    helm template dex dex --repo https://charts.dexidp.io --version "$DEX_CHART_VERSION" \
      --namespace dex -f "$v" > "$(rendered "$v")" || fail "helm template $(rel "$v")"
    Y check-pod "$(rendered "$v")" dex restricted || fail "$(rel "$v"): pod spec"
    pass "$(rel "$v"): renders; image pinned by digest; restricted securityContext"
  done
  cmp -s "${DEX_VALUES[0]}" "${DEX_VALUES[1]}" || fail "scenario 01 and 02 values differ"
  pass "scenarios 01 and 02 install identical values"

  echo "== helm template: NeuVector $NEUVECTOR_CHART_VERSION, with Fleet's kustomize post-render"
  # Pull first: for OCI charts, helm prints its pull notes on stdout.
  helm pull "$NEUVECTOR_CHART" --version "$NEUVECTOR_CHART_VERSION" --untar --untardir "$WORK/charts" \
    >/dev/null 2>&1 || fail "helm pull NeuVector"
  helm template neuvector "$WORK/charts/neuvector" \
    --namespace cattle-neuvector-system -f "$S/04-neuvector/neuvector/values.yaml" \
    > "$WORK/neuvector.yaml" || fail "helm template NeuVector"
  pass "scenarios/04-neuvector/neuvector/values.yaml renders"
  post_render "$WORK/neuvector.yaml" "$S/04-neuvector/neuvector/kustomize" "$WORK/neuvector-post.yaml" \
    || fail "kustomize build of the NeuVector post-render"
  Y host-aliases "$WORK/neuvector-post.yaml" neuvector-controller-pod neuvector-dex.example.com \
    || fail "hostAliases missing on the controller"
  pass "scenarios/04-neuvector/neuvector/kustomize adds hostAliases to neuvector-controller-pod"

  echo "== helm template: OpenEverest $OPENEVEREST_CHART_VERSION"
  helm template openeverest openeverest --repo https://openeverest.io/helm-charts/ \
    --version "$OPENEVEREST_CHART_VERSION" --namespace everest-system \
    -f "$S/05-openeverest/openeverest-values.yaml" > "$WORK/openeverest.yaml" 2>/dev/null \
    || fail "helm template OpenEverest"
  Y configmap-has "$WORK/openeverest.yaml" everest-settings oidc.config "clientId: openeverest" \
    || fail "everest-settings lacks the OIDC settings"
  Y configmap-has "$WORK/openeverest.yaml" everest-rbac policy.csv "github_team://TEAM_ID" \
    || fail "everest-rbac lacks the group policy"
  pass "scenarios/05-openeverest/openeverest-values.yaml renders everest-settings and everest-rbac"
  post_render "$WORK/openeverest.yaml" "$S/05-openeverest/kustomize" "$WORK/openeverest-post.yaml" \
    || fail "kustomize build of the OpenEverest post-render"
  Y host-aliases "$WORK/openeverest-post.yaml" everest-server everest-dex.example.com \
    || fail "hostAliases missing on everest-server"
  pass "scenarios/05-openeverest/kustomize adds hostAliases to everest-server"

  echo "== helm template: Epinio $EPINIO_CHART_VERSION"
  helm template epinio epinio --repo https://epinio.github.io/helm-charts --version "$EPINIO_CHART_VERSION" \
    --namespace epinio -f "$S/06-shared-dex/epinio-values.yaml" > "$WORK/epinio.yaml" 2>/dev/null \
    || fail "helm template Epinio"
  Y epinio-dex-config "$WORK/epinio.yaml" > "$WORK/epinio-dex-config.yaml"
  grep -q 'issuer: https://dex.example.com' "$WORK/epinio-dex-config.yaml" \
    || fail "Epinio's Dex has no connector to the shared Dex"
  pass "scenarios/06-shared-dex/epinio-values.yaml renders Epinio's Dex config with the shared-dex connector"

  echo "== kustomize build"
  for d in "$S/04-neuvector/neuvector/kustomize" "$S/05-openeverest/kustomize"; do
    kustomize build "$d" >/dev/null || fail "kustomize build $(rel "$d")"
    pass "kustomize build $(rel "$d")"
  done

  echo "== Fleet bundles"
  if command -v fleet >/dev/null 2>&1; then
    for d in "$S"/02-deploy-with-fleet/* "$S"/04-neuvector/*; do
      [ -f "$d/fleet.yaml" ] || continue
      (cd "$d" && fleet apply -o - "example-$(basename "$d")" . > "$WORK/bundle.yaml") \
        || fail "fleet apply $(rel "$d")"
      pass "fleet apply -o - $(rel "$d")"
    done
  else
    echo "SKIP  fleet CLI not on PATH (https://github.com/rancher/fleet/releases)"
  fi

  if [ -n "${KUBE_CONTEXT:-}" ]; then
    echo "== kubectl apply --dry-run=client (context $KUBE_CONTEXT)"
    while IFS= read -r f; do
      kubectl --context "$KUBE_CONTEXT" apply --dry-run=client -f "$f" >/dev/null \
        || fail "kubectl dry run $(rel "$f")"
      pass "kubectl apply --dry-run=client $(rel "$f")"
    done < <(find "$S" -name '*.yaml' ! -name '*values.yaml' ! -name fleet.yaml ! -name kustomization.yaml | sort)
  fi
}

# --- podman ---------------------------------------------------------------------

ENV_FILE="$WORK/secrets.env"
new_secrets() {
  {
    echo "RANCHER_OIDC_CLIENT_ID=client-e2etest"
    for v in RANCHER_OIDC_CLIENT_SECRET EXAMPLE_APP_SECRET NEUVECTOR_CLIENT_SECRET EPINIO_CLIENT_SECRET \
             NO_PKCE_APP_SECRET GOOGLE_CLIENT_SECRET; do
      echo "$v=$(openssl rand -hex 24)"
    done
    echo "GOOGLE_CLIENT_ID=000000000000-e2etest.apps.googleusercontent.com"
    echo "E2E_PASSWORD=password"
  } > "$ENV_FILE"
  # Epinio's Dex logs in to the shared Dex as client `epinio`.
  echo "SHARED_DEX_CLIENT_SECRET=$(grep '^EPINIO_CLIENT_SECRET=' "$ENV_FILE" | cut -d= -f2)" >> "$ENV_FILE"
  chmod 600 "$ENV_FILE"
}

wait_ready() { # wait_ready <telemetry port> <container>
  for _ in $(seq 1 60); do
    curl -fsS "http://127.0.0.1:$1/healthz/ready" >/dev/null 2>&1 && return 0
    podman container exists "$2" || return 1
    sleep 0.5
  done
  return 1
}

run_dex() { # run_dex <name> <http port> <telemetry port> <config dir> [extra podman args...]
  local name=$1 port=$2 tport=$3 dir=$4; shift 4
  podman rm -f "$name" >/dev/null 2>&1 || true
  # The pod's restricted securityContext, reproduced: UID 1001, no capabilities,
  # no privilege escalation, read-only root filesystem with a writable /tmp for
  # the entrypoint's gomplate pass. Connector failures and unknown config keys
  # are fatal here, so a typo cannot pass as a warning.
  podman run -d --name "$name" --network host \
    --user 1001:1001 --cap-drop ALL --security-opt no-new-privileges \
    --read-only --tmpfs /tmp:rw,size=16m \
    --env-file "$ENV_FILE" \
    -e DEX_CONTINUE_ON_CONNECTOR_FAILURE=false -e DEX_CONFIG_DISALLOW_UNKNOWN_FIELDS=true \
    -v "$dir:/etc/dex:ro" "$@" \
    "${RUN_IMAGE:-$DEX_IMAGE}" dex serve --web-http-addr "127.0.0.1:$port" --telemetry-addr "127.0.0.1:$tport" \
    /etc/dex/config.yaml >/dev/null
  if ! wait_ready "$tport" "$name"; then
    podman logs "$name" 2>&1 | grep -v -i secret | tail -15
    return 1
  fi
}

check_discovery() { # check_discovery <issuer>
  curl -fsS "$1/.well-known/openid-configuration" | python3 -I -c '
import json, sys
d = json.load(sys.stdin); iss = sys.argv[1]
assert d["issuer"] == iss, d["issuer"]
for k, path in (("authorization_endpoint", "/auth"), ("token_endpoint", "/token"),
                ("jwks_uri", "/keys"), ("userinfo_endpoint", "/userinfo")):
    assert d[k] == iss + path, (k, d[k])
assert "S256" in d["code_challenge_methods_supported"]
assert "groups" in d["scopes_supported"]
' "$1"
}

e2e() { # e2e <expected exit code> <e2e_login.py args...>
  local want=$1 out rc=0; shift
  out=$(set -a; . "$ENV_FILE"; set +a; python3 -I "$ROOT/validation/e2e_login.py" "$@") || rc=$?
  printf '%s\n' "$out"
  [ "$rc" = "$want" ]
}

LOCAL=(https://neuvector-dex.example.com=http://127.0.0.1:5556
       https://everest-dex.example.com=http://127.0.0.1:5556
       https://dex.example.com=http://127.0.0.1:5556
       https://auth.epinio.example.com=http://127.0.0.1:5557
       https://rancher.example.com/oidc=http://127.0.0.1:5560/oidc)

scenario_dex() { # scenario_dex <label> <values file> [extra podman args...]
  local label=$1 values=$2 dir="$WORK/$1"; shift 2
  mkdir -p "$dir"
  Y dex-config "$(rendered "$values")" > "$dir/chart-config.yaml"
  Y localize "$dir/chart-config.yaml" "${LOCAL[@]}" > "$dir/config.yaml"
  run_dex dex-under-test 5556 5558 "$dir" "$@" || fail "$label: dex serve did not become ready"
  check_discovery http://127.0.0.1:5556 || fail "$label: discovery document"
  pass "$label: dex serve ready with every connector initialized; discovery document correct"
}

has() { grep -q -- "$2" <<<"$1" || fail "$3"; }

dex_runs() {
  new_secrets
  podman pull -q "$DEX_IMAGE" >/dev/null
  mkdir -p "$WORK/fake-rancher"
  cp "$ROOT/validation/fake-rancher.yaml" "$WORK/fake-rancher/config.yaml"
  run_dex fake-rancher 5560 5561 "$WORK/fake-rancher" || fail "fake Rancher did not start"
  pass "fake Rancher provider on :5560 (PKCE S256 enforced, client secret required)"

  echo "== An app without PKCE, straight at the PKCE-only provider"
  out=$(e2e 2 --issuer http://127.0.0.1:5560/oidc --client-id no-pkce-app --client-secret-env NO_PKCE_APP_SECRET \
        --redirect-uri http://127.0.0.1:9000/callback --no-pkce --scope "openid profile") \
    || fail "expected the provider to refuse a login without PKCE: $out"
  pass "refused, as NeuVector is by Rancher: $out"

  echo "== Scenarios 01 and 02"
  scenario_dex s01 "${DEX_VALUES[0]}"
  out=$(e2e 0 --issuer http://127.0.0.1:5556 --client-id login-check --redirect-uri http://127.0.0.1:8000/callback) \
    || fail "s01: login-check: $out"
  has "$out" '"upstream_code_challenge_method": "S256"' "s01: Dex sent no S256 challenge upstream"
  has "$out" 'github_team://TEAM_ID' "s01: groups did not reach the ID token"
  pass "s01: login-check through Dex, S256 upstream, groups passed on: $out"

  echo "== Scenario 03"
  scenario_dex s03 "${DEX_VALUES[2]}"
  out=$(e2e 0 --issuer http://127.0.0.1:5556 --client-id example-app --client-secret-env EXAMPLE_APP_SECRET \
        --redirect-uri https://app.example.com/oauth2/callback --no-pkce) || fail "s03: confidential client: $out"
  has "$out" '"upstream_code_challenge_method": "S256"' "s03: Dex sent no S256 challenge upstream"
  has "$out" 'github_team://TEAM_ID' "s03: no groups for the confidential client"
  pass "s03: confidential client without PKCE; Dex used S256 upstream: $out"
  out=$(e2e 0 --issuer http://127.0.0.1:5556 --client-id example-spa \
        --redirect-uri https://spa.example.com/callback) || fail "s03: public client: $out"
  pass "s03: public client with PKCE and no secret: $out"
  out=$(e2e 3 --issuer http://127.0.0.1:5556 --client-id example-app \
        --redirect-uri https://app.example.com/oauth2/callback --no-pkce) \
    || fail "s03: confidential client accepted without its secret: $out"
  pass "s03: confidential client refused at the token endpoint without its secret"
  cors=$(curl -fsS -o /dev/null -D - -H 'Origin: https://spa.example.com' http://127.0.0.1:5556/.well-known/openid-configuration \
         | tr -d '\r' | grep -i '^access-control-allow-origin:' || true)
  [ "$cors" = "Access-Control-Allow-Origin: https://spa.example.com" ] || fail "s03: CORS for the SPA origin ($cors)"
  cors=$(curl -fsS -o /dev/null -D - -H 'Origin: https://evil.example.net' http://127.0.0.1:5556/.well-known/openid-configuration \
         | tr -d '\r' | grep -i '^access-control-allow-origin:' || true)
  [ -z "$cors" ] || fail "s03: CORS header for an origin not listed ($cors)"
  pass "s03: CORS header for https://spa.example.com only"

  echo "== Scenario 04"
  scenario_dex s04 "${DEX_VALUES[3]}"
  out=$(e2e 0 --issuer http://127.0.0.1:5556 --client-id neuvector --client-secret-env NEUVECTOR_CLIENT_SECRET \
        --redirect-uri https://neuvector.example.com/openId_auth --no-pkce) || fail "s04: neuvector client: $out"
  has "$out" '"upstream_code_challenge_method": "S256"' "s04: Dex sent no S256 challenge upstream"
  has "$out" 'github_team://TEAM_ID' "s04: no groups"
  pass "s04: NeuVector-style login (no PKCE) through Dex, S256 upstream, groups present: $out"

  echo "== Scenario 05"
  scenario_dex s05 "${DEX_VALUES[4]}"
  out=$(e2e 0 --issuer http://127.0.0.1:5556 --client-id openeverest \
        --redirect-uri https://everest.example.com/login-callback --scope "openid profile email groups") \
    || fail "s05: openeverest client: $out"
  has "$out" 'github_team://TEAM_ID' "s05: no groups"
  pass "s05: public PKCE client, as OpenEverest's UI signs in: $out"
  cors=$(curl -fsS -o /dev/null -D - -X OPTIONS -H 'Origin: https://everest.example.com' \
         -H 'Access-Control-Request-Method: POST' -H 'Access-Control-Request-Headers: content-type' \
         http://127.0.0.1:5556/token | tr -d '\r' | grep -i '^access-control-allow-origin:' || true)
  [ -n "$cors" ] || fail "s05: the token endpoint does not answer the browser's preflight"
  pass "s05: token endpoint answers the preflight from https://everest.example.com"

  echo "== Scenario 06"
  scenario_dex s06 "${DEX_VALUES[5]}"
  out=$(e2e 0 --issuer http://127.0.0.1:5556 --client-id neuvector --client-secret-env NEUVECTOR_CLIENT_SECRET \
        --redirect-uri https://neuvector.example.com/openId_auth --no-pkce) || fail "s06: neuvector: $out"
  pass "s06: neuvector client on the shared Dex: $out"
  out=$(e2e 0 --issuer http://127.0.0.1:5556 --client-id openeverest \
        --redirect-uri https://everest.example.com/login-callback --scope "openid profile email groups") \
    || fail "s06: openeverest: $out"
  pass "s06: openeverest client on the shared Dex: $out"
  mkdir -p "$WORK/s06-epinio"
  Y localize "$WORK/epinio-dex-config.yaml" https://dex.example.com=http://127.0.0.1:5556 \
    https://auth.epinio.example.com=http://127.0.0.1:5557 > "$WORK/s06-epinio/config.yaml"
  podman pull -q "$EPINIO_DEX_IMAGE" >/dev/null
  RUN_IMAGE=$EPINIO_DEX_IMAGE run_dex dex-chained 5557 5559 "$WORK/s06-epinio" || fail "s06: Epinio's Dex did not start"
  pass "s06: Epinio's Dex (Epinio's image and rendered config) starts with its connector to the shared Dex"
  out=$(e2e 0 --issuer http://127.0.0.1:5557 --client-id epinio-cli --redirect-uri http://127.0.0.1:8000/callback \
        --scope "openid offline_access profile email groups audience:server:client_id:epinio-api") \
    || fail "s06: Epinio CLI login through two Dex instances: $out"
  has "$out" 'github_team://TEAM_ID' "s06: groups lost in the chain"
  has "$out" '"email": "Example Admin"' "s06: email claim mapping"
  has "$out" '"approval_screens": 0' "s06: the shared Dex showed an approval screen"
  pass "s06: Epinio CLI login via Epinio's Dex, the shared Dex and the provider: $out"
  podman rm -f dex-chained >/dev/null

  echo "== Scenario 07"
  # A throwaway service account key with a fresh RSA key: Dex parses the file
  # when the connector starts, and uses it only to call the Admin SDK at login.
  openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$WORK/sa.pem" 2>/dev/null
  python3 -I -c '
import json, sys
print(json.dumps({"type": "service_account", "project_id": "example", "private_key_id": "0",
  "private_key": open(sys.argv[1]).read(), "client_email": "dex@example.iam.gserviceaccount.com",
  "client_id": "0", "token_uri": "https://oauth2.googleapis.com/token"}))' "$WORK/sa.pem" > "$WORK/sa.json"
  chmod 644 "$WORK/sa.json"
  scenario_dex s07 "${DEX_VALUES[6]}" -v "$WORK/sa.json:/etc/dex-google/service-account.json:ro"
  loc=$(curl -fsS -o /dev/null -w '%{redirect_url}' "http://127.0.0.1:5556/auth?client_id=login-check&redirect_uri=http%3A%2F%2F127.0.0.1%3A8000%2Fcallback&response_type=code&scope=openid+profile+email+groups&state=e2e&code_challenge=$(openssl rand -hex 22)&code_challenge_method=S256")
  while [ -n "$loc" ] && [ "${loc#http://127.0.0.1:5556}" != "$loc" ]; do
    loc=$(curl -fsS -o /dev/null -w '%{redirect_url}' "$loc")
  done
  case "$loc" in
    https://accounts.google.com/*hd=example.com*) pass "s07: Google connector initialized; login redirects to accounts.google.com with hd=example.com" ;;
    *) fail "s07: unexpected redirect to ${loc%%\?*}" ;;
  esac
}

case "${1:-all}" in
  render) render ;;
  dex) render >/dev/null; dex_runs ;;
  all) render; dex_runs ;;
  *) echo "usage: $0 [render|dex|all]"; exit 2 ;;
esac
echo "All checks passed."
