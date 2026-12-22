# How to authenticate apps with Rancher through Dex

This guide connects Dex to [Rancher's OIDC provider](https://documentation.suse.com/cloudnative/rancher-manager/v2.16/en/rancher-admin/users/authn-and-authz/configure-oidc-provider.html) and registers apps with Dex, so that users sign in to those apps with their Rancher account and the apps receive the user's Rancher groups. It covers the four settings that make the chain work: PKCE between Dex and Rancher, the `groups` scope on Rancher's `OIDCClient`, the client type of each app, and CORS for apps that run in the browser.

The files in this folder:

- [`oidcclient.yaml`](oidcclient.yaml): Dex's registration with Rancher.
- [`values.yaml`](values.yaml): Dex chart values with Rancher as the upstream, one confidential app, one browser app and a test client. Scenarios [01](../01-deploy-from-rancher-apps) and [02](../02-deploy-with-fleet) install the same file without the two app clients.
- [`rancher-oidc-cors.yaml`](rancher-oidc-cors.yaml): optional CORS headers on Rancher's `/oidc` path, for the one case that needs them.

Contents: [Prerequisites](#prerequisites) · [1. Dex's registration in Rancher](#1-dexs-registration-in-rancher) · [2. Rancher's discovery document](#2-ranchers-discovery-document) · [3. Rancher's credentials for Dex](#3-ranchers-credentials-for-dex) · [4. The Rancher connector](#4-the-rancher-connector) · [5. App clients](#5-app-clients) · [6. CORS for browser apps](#6-cors-for-browser-apps) · [7. Installation](#7-installation) · [Verification](#verification) · [Troubleshooting](#troubleshooting) · [Cleanup](#cleanup) · [Validation](#validation) · [Sources](#sources)

## Prerequisites

- Rancher 2.14 or later with the `oidc-provider` feature flag active (**Global Settings > Feature Flags**; on by default only in Rancher Prime).
- A host name for Dex, `dex.example.com` here, routed to the downstream cluster's ingress controller with a certificate the apps trust.
- Two kubectl contexts. The commands call them `rancher-local`, for Rancher's management cluster, and `downstream`, for the cluster that runs Dex.
- `helm` 3, `jq`, and `python3` for the login test.

The following diagram shows where each setting in this guide applies.

```mermaid
flowchart LR
    accTitle: Settings between apps, Dex and Rancher
    accDescr: A confidential app and a browser app sign in at Dex. Dex signs in at Rancher's OIDC provider with PKCE S256, its client secret and the groups scope. Rancher reads users and groups from its own auth provider.
    app["Confidential app<br/>(server-side, has a secret)"] -- "code flow, secret,<br/>PKCE optional" --> dex
    spa["Browser app<br/>(public, no secret)"] -- "code flow, PKCE,<br/>CORS: web.allowedOrigins" --> dex
    dex["Dex<br/>connector type oidc"] -- "PKCE S256, client secret,<br/>scopes: openid profile groups" --> rancher["Rancher /oidc<br/>OIDCClient with spec.scopes"]
    rancher --> idp["Rancher's auth provider<br/>(GitHub, AD, Keycloak...)"]
```

*Figure 1. Apps only talk to Dex; Dex is the only client of Rancher's provider.*

## 1. Dex's registration in Rancher

Register Dex as a client of Rancher's provider. [`oidcclient.yaml`](oidcclient.yaml) lists Dex's callback as the redirect URI and allows the `groups` scope:

```yaml
spec:
  redirectURIs:
    - https://dex.example.com/callback
  scopes:
    - openid
    - profile
    - groups
```

Without `spec.scopes`, Rancher lets a client ask only for `openid`, `profile` and `offline_access`, and rejects a request for `groups` with `invalid scope: groups` ([provider source](https://github.com/rancher/rancher/tree/v2.16.0/pkg/oidc/provider)). Rancher's own form under **Users & Authentication > OIDC Apps** has [no field for scopes](https://github.com/rancher/dashboard/blob/master/shell/edit/management.cattle.io.oidcclient.vue), so create the client with kubectl, or add the field afterward with **Edit YAML**.

```sh
kubectl --context rancher-local apply -f oidcclient.yaml
kubectl --context rancher-local get oidcclient dex -o jsonpath='{.status.clientID}{"\n"}'
```

The second command prints the client ID that Rancher generated, such as `client-xxxxxxxxxx`. Rancher keeps the matching secret in the Secret `cattle-oidc-client-secrets/<client ID>`, key `client-secret-1`.

Change this object in place from now on. Deleting and recreating it gives Dex a new client ID, and Dex then fails until you update its Secret. [Scenario 02](../02-deploy-with-fleet) protects it with `helm.sh/resource-policy: keep` for that reason.

## 2. Rancher's discovery document

Check that the provider answers and what it offers:

```sh
curl -s https://rancher.example.com/oidc/.well-known/openid-configuration \
  | jq '{issuer, code_challenge_methods_supported, scopes_supported}'
```

```json
{
  "issuer": "https://rancher.example.com/oidc",
  "code_challenge_methods_supported": ["S256"],
  "scopes_supported": ["openid", "profile", "offline_access"]
}
```

`groups` is missing from `scopes_supported` even though Rancher honors it for clients that list it in `spec.scopes`, so do not rely on the discovery document to tell you whether groups work. An HTTP 404 means the `oidc-provider` feature flag is off. Rancher 2.15 answers `no OIDCClients configured` until at least one `OIDCClient` exists, which is why this check comes after step 1.

## 3. Rancher's credentials for Dex

Dex reads Rancher's client ID and secret from two environment variables, `RANCHER_OIDC_CLIENT_ID` and `RANCHER_OIDC_CLIENT_SECRET`, which the chart fills from the Secret `dex-rancher-oidc` (`envFrom` in the values). Copy them from Rancher without printing the secret:

```sh
kubectl --context downstream apply -f ../01-deploy-from-rancher-apps/namespace.yaml

CLIENT_ID=$(kubectl --context rancher-local get oidcclient dex -o jsonpath='{.status.clientID}')
kubectl --context downstream -n dex create secret generic dex-rancher-oidc \
  --from-literal=RANCHER_OIDC_CLIENT_ID="$CLIENT_ID" \
  --from-file=RANCHER_OIDC_CLIENT_SECRET=<(kubectl --context rancher-local -n cattle-oidc-client-secrets \
      get secret "$CLIENT_ID" -o jsonpath='{.data.client-secret-1}' | base64 -d)
```

The process substitution hands the secret to kubectl as a file, so it appears neither on screen nor in the shell history. For a GitOps setup, [scenario 02](../02-deploy-with-fleet) copies the secret into a secret store with a `PushSecret` on Rancher's management cluster and back out with an `ExternalSecret` on the downstream cluster.

Dex reads both variables only when it starts. After a rotation (Rancher's `cattle.io/oidc-client-secret-regenerate` annotation), update the Secret and restart Dex with `kubectl -n dex rollout restart deploy/dex`.

## 4. The Rancher connector

The [`oidc` connector](https://dexidp.io/docs/connectors/oidc/) in [`values.yaml`](values.yaml):

```yaml
connectors:
  - type: oidc
    id: rancher
    name: Rancher
    config:
      issuer: https://rancher.example.com/oidc
      clientID: $RANCHER_OIDC_CLIENT_ID
      clientSecret: $RANCHER_OIDC_CLIENT_SECRET
      redirectURI: https://dex.example.com/callback
      pkceChallenge: S256
      scopes:
        - profile
        - groups
      insecureEnableGroups: true
      getUserInfo: true
```

- `clientID` and `clientSecret` are expanded from the environment. Dex does that in connector configuration while `DEX_EXPAND_ENV` is true, its default.
- `redirectURI` must be Dex's issuer followed by `/callback`, and the same URL must be in the `OIDCClient`'s `redirectURIs`.
- `pkceChallenge: S256` makes Dex send an S256 code challenge with every request to Rancher and the matching verifier with every token exchange. PKCE support in Dex's `oidc` connector dates from v2.45.0 ([dexidp/dex#3777](https://github.com/dexidp/dex/pull/3777)). Left empty, Dex would pick S256 from Rancher's discovery document; setting it removes that dependency.
- `scopes` replaces Dex's default of `profile email` ([`oidc.go`](https://github.com/dexidp/dex/blob/v2.46.1/connector/oidc/oidc.go)). Rancher issues no `email` claim, and an `OIDCClient` without `email` in `spec.scopes` refuses the request. Dex adds `openid` itself.
- `insecureEnableGroups: true` makes Dex read the `groups` claim, and `getUserInfo: true` merges the claims from Rancher's userinfo endpoint.

Rancher's group values are its group principal names, such as `github_team://<team ID>` or `github_org://<org ID>`, and Dex passes them on unchanged. Apps map these strings to roles, so use them verbatim. To list a user's principals with their display names, read the user's `UserAttribute` on Rancher's management cluster (the user ID is the `u-...` name in **Users & Authentication > Users**):

```sh
kubectl --context rancher-local get userattribute <user ID> \
  -o jsonpath='{range .GroupPrincipals.*.Items[*]}{.metadata.name}{"\t"}{.displayName}{"\n"}{end}'
```

## 5. App clients

Give each server-side app a confidential client (`secretEnv`), and each browser app or CLI a public client (`public: true`) that uses PKCE, as the [IETF guidance for browser-based apps](https://datatracker.ietf.org/doc/draft-ietf-oauth-browser-based-apps/) recommends. The [README](../../README.md#dex-between-rancher-and-apps) compares the two kinds. Toward Rancher, Dex stays a confidential client that uses PKCE whatever kind each app is.

The static clients in [`values.yaml`](values.yaml):

```yaml
staticClients:
  - id: example-app
    name: Example app
    secretEnv: EXAMPLE_APP_SECRET
    redirectURIs:
      - https://app.example.com/oauth2/callback
  - id: example-spa
    name: Example single-page app
    public: true
    redirectURIs:
      - https://spa.example.com/callback
```

Each static client needs an `id` and a `name`, and Dex only redirects to a URI listed in `redirectURIs`, character for character. Create the confidential client's secret, and give the same value to the app:

```sh
kubectl --context downstream -n dex create secret generic dex-clients \
  --from-file=EXAMPLE_APP_SECRET=<(openssl rand -hex 32)
kubectl --context downstream -n dex get secret dex-clients \
  -o jsonpath='{.data.EXAMPLE_APP_SECRET}' | base64 -d > example-app-secret   # hand to the app, then delete
```

With External Secrets, generate the value once in your secret store and read it from both namespaces instead.

## 6. CORS for browser apps

A browser app reads Dex's discovery document and keys and posts to Dex's token endpoint from its own origin, so Dex must answer those cross-origin requests:

```yaml
web:
  allowedOrigins:
    - https://spa.example.com
  allowedHeaders:
    - Authorization
    - Content-Type
```

Dex applies these headers to its discovery, token, keys and userinfo endpoints ([`router.go`](https://github.com/dexidp/dex/blob/v2.46.1/server/router/router.go)). It always allows the request headers Accept, Accept-Language, Content-Language and Origin; a browser preflight that asks for any other header, such as `Content-Type: application/json`, gets HTTP 403 unless the header is listed here.

Rancher needs no CORS change for apps that sign in through Dex, because the browser never calls Rancher's endpoints from JavaScript; it only follows redirects. The provider itself sends no usable CORS headers ([`provider.go`](https://github.com/rancher/rancher/blob/v2.16.0/pkg/oidc/provider/provider.go)). [`rancher-oidc-cors.yaml`](rancher-oidc-cors.yaml) adds them on `/oidc` with a Traefik `Middleware` and `IngressRoute`, for the rare app whose server holds the secret but whose browser code reads Rancher's keys or userinfo. It does not let a browser-only app sign in at Rancher directly, because Rancher still requires the client secret at its token endpoint, with or without PKCE.

## 7. Installation

Install, or upgrade, Dex with these values. The command assumes the namespace and both Secrets from steps 3 and 5 exist:

```sh
helm upgrade --install dex dex --repo https://charts.dexidp.io --version 0.26.0 \
  --kube-context downstream -n dex -f values.yaml
kubectl --context downstream -n dex rollout status deploy/dex
```

Because the [chart](https://github.com/dexidp/helm-charts/tree/master/charts/dex) puts a checksum of the configuration on the pod, a change to `config` restarts Dex. A change to a Secret does not; restart Dex yourself after one.

## Verification

1. Dex's discovery document names the right issuer:

   ```sh
   curl -s https://dex.example.com/.well-known/openid-configuration | jq -r .issuer
   ```

   Expected: `https://dex.example.com`.

2. Dex sends Rancher an S256 challenge and the `groups` scope. This request uses the public test client `login-check`, follows Dex's first two redirects, and prints the parts of the URL Dex sends the browser to:

   ```sh
   AUTH="https://dex.example.com/auth?client_id=login-check&redirect_uri=http%3A%2F%2F127.0.0.1%3A8000%2Fcallback&response_type=code&scope=openid+profile+groups&state=check&code_challenge=$(openssl rand -hex 22)&code_challenge_method=S256"
   URL=$(curl -s -o /dev/null -w '%{redirect_url}' "$AUTH")
   URL=$(curl -s -o /dev/null -w '%{redirect_url}' "$URL")
   python3 -c 'import sys, urllib.parse as u; p = u.urlparse(sys.argv[1]); q = u.parse_qs(p.query); print(p.netloc + p.path, q["code_challenge_method"], q["scope"])' "$URL"
   ```

   Expected: `rancher.example.com/oidc/authorize ['S256'] ['openid profile groups']`.

3. A complete login returns your groups. On a machine with a browser, run [`tools/login-check.py`](../../tools/login-check.py), open the URL it prints, and sign in to Rancher if asked:

   ```sh
   python3 ../../tools/login-check.py --issuer https://dex.example.com
   ```

   It prints the ID token's claims. Check that `iss` is `https://dex.example.com` and that `groups` lists your Rancher group principals.

4. Your apps sign in. For the confidential app, its login page sends you through Dex and Rancher and back; for the browser app, the browser's developer tools show the token request to Dex succeeding without a CORS error.

Remove the `login-check` client from the values once your apps work.

## Troubleshooting

| Symptom | Cause | Fix |
| --- | --- | --- |
| Dex restarts; its log ends with `failed to open all connectors (1/1)` | Dex cannot fetch `https://rancher.example.com/oidc/.well-known/openid-configuration` (DNS, network or certificate), and exits when no connector opens. | Fix name resolution or trust from the Dex pod; see [scenario 04](../04-neuvector) for the `hostAliases` pattern. |
| Rancher sends the browser back with `invalid_scope` and `invalid scope: groups` | The `OIDCClient` has no `groups` in `spec.scopes`. | Add it (step 1). |
| Rancher shows `redirect_uri is not registered` | Dex's callback differs from `spec.redirectURIs`. | Make both `https://dex.example.com/callback`. |
| Dex's log shows `failed to get token` with `invalid client_secret` | The Secret holds an old or wrong secret, or Dex has not restarted since it changed. | Repeat step 3 and restart Dex. |
| Dex shows `Unregistered redirect_uri.` | The app's redirect URI is not in its static client's `redirectURIs`. | Copy the URI from the browser's address bar into the values. |
| The ID token has no `groups` | The app did not ask for the `groups` scope, or the connector lacks `insecureEnableGroups`. | Add `groups` to the app's scopes; check step 4. |
| The browser console shows a CORS error on `/token` | The app's origin is not in `web.allowedOrigins`, or it sends a header not in `allowedHeaders`. | Add the origin or header (step 6). |

## Cleanup

```sh
helm uninstall dex --kube-context downstream -n dex
kubectl --context downstream -n dex delete secret dex-rancher-oidc dex-clients
kubectl --context rancher-local delete oidcclient dex
```

Deleting the `OIDCClient` also deletes its Secret in `cattle-oidc-client-secrets`. A new one gets a new client ID.

## Validation

Run on 2026-12-22 with [`validation/validate.sh`](../../validation):

- `helm template` with chart 0.26.0 renders these values with the image pinned by digest and a `restricted` pod security context.
- The pinned image runs this configuration in podman as UID 1001, with a read-only root filesystem and no capabilities; Dex starts with unknown configuration keys and connector failures treated as fatal, and serves the expected discovery document.
- Against a local stand-in for Rancher that enforces S256 PKCE and the client secret: `example-app` signs in without PKCE and receives the stand-in's `github_team://` groups; Dex sent S256 upstream in every login; `example-app` without its secret is refused at the token endpoint; `example-spa` signs in with PKCE and no secret; CORS headers appear for `https://spa.example.com` and not for another origin.
- On a Harvester (RKE2) cluster managed by Rancher 2.15.3, the same connector configuration, installed through Rancher Apps in [scenario 01](../01-deploy-from-rancher-apps), redirected to Rancher's `/oidc/authorize` with `code_challenge_method=S256` and `scope=openid profile groups` (verification step 2).

Not run: a complete login against a real Rancher provider with these exact values. The configuration of [scenario 04](../04-neuvector), which uses the same connector settings, signs users in to NeuVector against Rancher 2.15.3 in production, groups included.

## Sources

- Rancher OIDC provider documentation: https://documentation.suse.com/cloudnative/rancher-manager/v2.16/en/rancher-admin/users/authn-and-authz/configure-oidc-provider.html
- Rancher OIDC provider source, v2.16.0: https://github.com/rancher/rancher/tree/v2.16.0/pkg/oidc/provider
- Rancher dashboard OIDC client form: https://github.com/rancher/dashboard/blob/master/shell/edit/management.cattle.io.oidcclient.vue
- Dex `oidc` connector: https://dexidp.io/docs/connectors/oidc/
- Dex `oidc` connector source, v2.46.1: https://github.com/dexidp/dex/blob/v2.46.1/connector/oidc/oidc.go
- Dex PKCE in the `oidc` connector, pull request 3777: https://github.com/dexidp/dex/pull/3777
- Dex router with CORS, v2.46.1: https://github.com/dexidp/dex/blob/v2.46.1/server/router/router.go
- Dex Helm chart: https://github.com/dexidp/helm-charts/tree/master/charts/dex
- OAuth 2.0 for Browser-Based Applications (IETF draft): https://datatracker.ietf.org/doc/draft-ietf-oauth-browser-based-apps/
