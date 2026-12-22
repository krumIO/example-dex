<!--
owner: Krumware platform engineering
version: 0.1.0
last_updated: 2026-12-22
docs_standard: STD-010
docs_standard_version: 0.0.1
-->

# How to sign in to OpenEverest with Rancher through Dex

This guide gives OpenEverest (formerly Percona Everest) a single sign-on login with Rancher identities, through Dex, and grants OpenEverest roles by Rancher group.

OpenEverest's UI runs the OIDC login in the browser, as a public client with PKCE: its OIDC settings have only an issuer URL, a client ID and scopes, with no place for a client secret. Rancher's provider [requires a client secret at its token endpoint](https://github.com/rancher/rancher/blob/v2.16.0/pkg/oidc/provider/token.go), PKCE or not, so OpenEverest cannot sign in at Rancher directly; it gets `invalid client_secret` at the callback. Dex keeps Rancher's secret on the server side and offers OpenEverest the public PKCE client it expects.

The files in this folder:

- [`oidcclient.yaml`](../../manifests/openeverest/oidcclient.yaml): Dex's registration with Rancher.
- [`dex-values.yaml`](../../manifests/openeverest/dex-values.yaml): Dex chart values with the public client `openeverest` and CORS for OpenEverest's origin.
- [`openeverest-values.yaml`](../../manifests/openeverest/openeverest-values.yaml): OpenEverest chart 1.18.0 values for OIDC and group-based RBAC.
- [`kustomize/kustomization.yaml`](../../manifests/openeverest/kustomize/kustomization.yaml): an optional post-render that lets `everest-server` reach the issuer.

The following diagram shows the login. In it, the browser runs the whole OIDC flow against Dex, and only Dex talks to Rancher's token endpoint.

```mermaid
sequenceDiagram
    accTitle: OpenEverest login through Dex
    accDescr: OpenEverest's UI in the browser sends the user to Dex with a PKCE challenge. Dex signs in at Rancher with its own PKCE challenge and client secret. Dex returns a code to the browser, which exchanges it at Dex's token endpoint across origins, allowed by Dex's CORS headers. The browser hands the ID token to everest-server, which verifies it against Dex's keys.
    participant B as Browser (OpenEverest UI)
    participant D as Dex
    participant R as Rancher /oidc
    participant S as everest-server
    B->>D: GET /auth (client_id=openeverest, PKCE)
    D-->>B: Redirect to Rancher (Dex's own PKCE)
    B->>R: GET /oidc/authorize
    R-->>B: Redirect to Dex /callback with a code
    B->>D: GET /callback
    D->>R: POST /oidc/token (client secret, verifier)
    D-->>B: Redirect to /login-callback with Dex's code
    B->>D: POST /token from https://everest.example.com (CORS, verifier, no secret)
    D-->>B: ID token with groups
    B->>S: ID token
    S->>D: GET /keys (verify iss, aud, age)
    S-->>B: OpenEverest session
```

*Figure 1. OpenEverest's UI is a public client of Dex; Dex is the confidential client of Rancher.*

Contents: [Prerequisites](#prerequisites) · [1. Register Dex in Rancher](#1-register-dex-in-rancher) · [2. Install Dex](#2-install-dex) · [3. Configure OpenEverest](#3-configure-openeverest) · [4. Make the issuer reachable from everest-server](#4-make-the-issuer-reachable-from-everest-server) · [5. Verify the login](#5-verify-the-login) · [Rollback](#rollback) · [Troubleshooting](#troubleshooting) · [Sources](#sources) · [Validation](#validation)

## Prerequisites

- Rancher 2.14 or later with the `oidc-provider` feature flag active.
- Host names for OpenEverest (`everest.example.com`) and its Dex (`everest-dex.example.com`), both over HTTPS, with certificates that browsers and the `everest-server` container trust.
- OpenEverest installed from the `openeverest` chart 1.18.0, or about to be.

Run every command from the root of this repository.

## 1. Register Dex in Rancher

Register Dex with Rancher's provider and copy Rancher's client credentials into Dex's namespace, as in [the Rancher upstream guide, steps 1 and 3](authenticate-apps-with-rancher-through-dex.md#1-register-dex-in-rancher), with this folder's [`oidcclient.yaml`](../../manifests/openeverest/oidcclient.yaml) (client `everest-dex`) and the namespace `everest-dex`:

```sh
kubectl --context rancher-local apply -f manifests/openeverest/oidcclient.yaml

kubectl --context downstream create namespace everest-dex
kubectl --context downstream label namespace everest-dex \
  pod-security.kubernetes.io/enforce=restricted pod-security.kubernetes.io/warn=restricted

CLIENT_ID=$(kubectl --context rancher-local get oidcclient everest-dex -o jsonpath='{.status.clientID}')
kubectl --context downstream -n everest-dex create secret generic dex-rancher-oidc \
  --from-literal=RANCHER_OIDC_CLIENT_ID="$CLIENT_ID" \
  --from-file=RANCHER_OIDC_CLIENT_SECRET=<(kubectl --context rancher-local -n cattle-oidc-client-secrets \
      get secret "$CLIENT_ID" -o jsonpath='{.data.client-secret-1}' | base64 -d)
```

## 2. Install Dex

[`dex-values.yaml`](../../manifests/openeverest/dex-values.yaml) registers OpenEverest as a public client and allows its origin:

```yaml
web:
  allowedOrigins:
    - https://everest.example.com
  allowedHeaders:
    - Authorization
    - Content-Type
staticClients:
  - id: openeverest
    name: OpenEverest
    public: true
    redirectURIs:
      - https://everest.example.com/login-callback
    postLogoutRedirectURIs:
      - https://everest.example.com
```

- `public: true`: the client has no secret; Dex requires the exact redirect URI instead, and OpenEverest proves the login with PKCE.
- `redirectURIs`: OpenEverest's sign-in callback is `<EVEREST_URL>/login-callback`, and its sign-out redirect is `<EVEREST_URL>`.
- `web.allowedOrigins` ([`router.go`](https://github.com/dexidp/dex/blob/v2.46.1/server/router/router.go)): OpenEverest's UI fetches Dex's discovery document and keys and posts to Dex's token endpoint from `https://everest.example.com`, so Dex must send CORS headers for that origin. `Content-Type` is listed so that a preflight asking for it is not refused.

Install Dex:

```sh
helm upgrade --install everest-dex dex --repo https://charts.dexidp.io --version 0.26.0 \
  --kube-context downstream -n everest-dex -f manifests/openeverest/dex-values.yaml
```

## 3. Configure OpenEverest

[`openeverest-values.yaml`](../../manifests/openeverest/openeverest-values.yaml) sets the OIDC settings and an RBAC policy that makes a Rancher group admin:

```yaml
server:
  oidc:
    issuerUrl: https://everest-dex.example.com
    clientId: openeverest
    scopes: [openid, profile, email, groups]
  rbac:
    enabled: true
    policy: |
      g, admin, role:admin
      g, github_team://TEAM_ID, role:admin
```

Ask for the `groups` scope, because [OpenEverest's default](https://github.com/openeverest/everest-doc/blob/main/docs/administer/Idp_groups_integration.md) is `openid profile email`, and without `groups` its RBAC has only the user's subject to match. Dex's subject is an opaque string derived from the Rancher user ID and the connector, so policies keyed on groups are easier to read and keep. Keep `g, admin, role:admin` so that the built-in `admin` account stays a break-glass login.

For a new install, these values are enough:

```sh
helm upgrade --install everest-core openeverest --repo https://openeverest.io/helm-charts/ --version 1.18.0 \
  --kube-context downstream -n everest-system --create-namespace -f manifests/openeverest/openeverest-values.yaml
```

> [!WARNING]
> On an existing install, `server.oidc` and `server.rbac` change nothing. The [chart](https://github.com/openeverest/helm-charts) renders the ConfigMaps `everest-settings` and `everest-rbac` only when `.Release.IsInstall` is true, and keeps them afterward with `helm.sh/resource-policy: keep`, so `helm upgrade` and Fleet leave them as they are.

On an existing install, change the settings in the cluster instead:

```sh
everestctl settings oidc configure --issuer-url https://everest-dex.example.com \
  --client-id openeverest --scopes openid,profile,email,groups

kubectl --context downstream -n everest-system edit configmap everest-rbac   # policy.csv
kubectl --context downstream -n everest-system rollout restart deploy/everest-server
```

`everestctl` writes `everest-settings` and restarts `everest-server`, which reads its OIDC settings only when it starts. Keep the values file in step with the ConfigMaps, so that a rebuilt cluster gets the same settings.

## 4. Make the issuer reachable from everest-server

`everest-server` fetches Dex's discovery document when it starts, at the issuer URL, and accepts only ID tokens whose `iss` is that URL. If it cannot fetch the document, for example because cluster DNS cannot resolve `everest-dex.example.com`, the server does not start at all. It exits with `failed to get OIDC provider config`, and password login is unavailable too. Use the same pattern as [the NeuVector guide, step 4](sign-in-to-neuvector-with-rancher-through-dex.md#4-make-the-issuer-reachable-from-the-controller): a Service with a fixed ClusterIP in front of the ingress controller, and a `hostAliases` entry on `everest-server`. The chart has no value for it. With Fleet, [`kustomize/kustomization.yaml`](../../manifests/openeverest/kustomize/kustomization.yaml) adds it as a post-render (`kustomize.dir`). Without Fleet, patch the Deployment after each install or upgrade:

```sh
kubectl --context downstream -n everest-system patch deployment everest-server --type json \
  -p '[{"op":"add","path":"/spec/template/spec/hostAliases","value":[{"ip":"10.43.0.45","hostnames":["everest-dex.example.com"]}]}]'
```

## 5. Verify the login

1. `everest-server` loaded the settings:

   ```sh
   kubectl --context downstream -n everest-system get configmap everest-settings -o jsonpath='{.data.oidc\.config}'
   kubectl --context downstream -n everest-system logs deploy/everest-server | grep -i -E 'oidc|sso'
   ```

   The first command shows the issuer and client ID. `everest-server` is running, and its log has neither `failed to get OIDC provider config` nor `SSO is disabled`.

2. Dex answers OpenEverest's origin:

   ```sh
   curl -s -o /dev/null -D - -H 'Origin: https://everest.example.com' \
     https://everest-dex.example.com/.well-known/openid-configuration | grep -i '^access-control-allow-origin'
   ```

   Expected: `Access-Control-Allow-Origin: https://everest.example.com`.

3. Single sign-on grants your group's permissions. Open `https://everest.example.com`, choose the single sign-on login, sign in to Rancher if asked, and check that OpenEverest shows what your group may see. The browser's developer tools show the request to Dex's `/token` succeeding without a CORS error.

## Rollback

1. Restore OpenEverest's previous login settings. Run `everestctl settings oidc configure` with your previous settings, or remove `oidc.config` from `everest-settings` and restart `everest-server`. Password login keeps working throughout.
2. Delete the Dex release, its namespace and the `OIDCClient`:

   ```sh
   helm uninstall everest-dex --kube-context downstream -n everest-dex
   kubectl --context downstream delete namespace everest-dex
   kubectl --context rancher-local delete oidcclient everest-dex
   ```

## Troubleshooting

| Symptom | Cause | Fix |
| --- | --- | --- |
| `invalid client_secret` at `/login-callback` | OpenEverest points at Rancher directly. | Point `issuerUrl` at Dex. |
| `everest-server` restarts; its log shows `failed to get OIDC provider config` | The server cannot fetch the issuer's discovery document when it starts. | Step 4, or fix DNS and certificate trust. |
| No single sign-on button; the log shows `SSO is disabled because the OIDC settings are invalid` | The discovery document lacks `jwks_uri`, or `clientId` is empty. Password login still works. | Check `everest-settings`. |
| A values change to `server.oidc` or `server.rbac` has no effect | Both ConfigMaps are written at install only. | Step 3, existing installs. |
| `ID token was issued ... ago, only tokens issued within 5m0s are accepted` | The clocks of the cluster nodes and Dex's node differ, or the exchange was delayed. | Fix time synchronization on the nodes. |
| Login works but every page is empty | No RBAC rule matches the user's groups. | Check the `groups` scope, then the group strings in `policy.csv`. |

Errors that Dex or Rancher's provider reports in any guide are listed under Known errors in the [Dex](../reference/dex.md#known-errors) and [Rancher OIDC provider](../reference/rancher-oidc-provider.md#known-errors) references.

## Sources

- OpenEverest SSO documentation: https://github.com/openeverest/everest-doc/blob/main/docs/security/sso_idp_integration.md
- OpenEverest groups in RBAC: https://github.com/openeverest/everest-doc/blob/main/docs/administer/Idp_groups_integration.md
- OpenEverest Helm chart: https://github.com/openeverest/helm-charts
- Rancher `token.go` (client secret check), v2.16.0: https://github.com/rancher/rancher/blob/v2.16.0/pkg/oidc/provider/token.go
- Dex router with CORS, v2.46.1: https://github.com/dexidp/dex/blob/v2.46.1/server/router/router.go

For every setting, see the [Dex reference](../reference/dex.md) and the [Rancher OIDC provider reference](../reference/rancher-oidc-provider.md).

## Validation

Run on 2026-12-22 with [`validation/validate.sh`](../../validation/validate.sh):

- `helm template` renders the `openeverest` chart 1.18.0 with these values: `everest-settings` carries the issuer and `clientId: openeverest`, and `everest-rbac` the group policy. `kustomize build` over that output adds the `hostAliases` entry to `everest-server`.
- Dex's values render with a `restricted` pod security context, and the pinned image runs them in podman. A login with the public client `openeverest`, PKCE and no secret, which is how OpenEverest's UI signs in, succeeds through Dex against a local stand-in for Rancher, and the ID token carries the stand-in's groups. Dex answers a browser preflight from `https://everest.example.com` to its token endpoint.

Not run: OpenEverest itself. Its OIDC behavior here comes from its [documentation](https://github.com/openeverest/everest-doc/blob/main/docs/security/sso_idp_integration.md) and source at v1.18.0 ([`settings.go`](https://github.com/openeverest/openeverest/blob/v1.18.0/pkg/common/settings.go), [`idtoken.go`](https://github.com/openeverest/openeverest/blob/v1.18.0/pkg/oidc/idtoken.go), [`everest.go`](https://github.com/openeverest/openeverest/blob/v1.18.0/internal/server/everest.go)), and the `invalid client_secret` failure against Rancher was observed in a production attempt to sign in to OpenEverest with Rancher directly.
