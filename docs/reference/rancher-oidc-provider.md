<!--
owner: Krumware platform engineering
version: 0.1.0
last_updated: 2026-12-22
docs_standard: STD-010
docs_standard_version: 0.0.1
-->

# Rancher OIDC provider

Rancher's OIDC provider lets other apps sign users in with their Rancher account. For why Dex sits in front of it, see [Dex between Rancher and apps](../explanation/dex-between-rancher-and-apps.md). To connect Dex to it, see [How to authenticate apps with Rancher through Dex](../how-to/authenticate-apps-with-rancher-through-dex.md).

## Behavior

| Behavior | Detail | Source |
| --- | --- | --- |
| Availability | Rancher 2.12 and later. Feature flag `oidc-provider`, on by default only in Rancher Prime. | [`pkg/oidc/provider`](https://github.com/rancher/rancher/tree/v2.12.0/pkg/oidc/provider) first appears in v2.12.0; [`feature.go`](https://github.com/rancher/rancher/blob/v2.16.0/pkg/features/feature.go) |
| Issuer | `https://<rancher>/oidc`. Endpoints `/oidc/authorize`, `/oidc/token`, `/oidc/userinfo`, `/oidc/.well-known/jwks.json`. | [`provider.go`](https://github.com/rancher/rancher/blob/v2.16.0/pkg/oidc/provider/provider.go), [`token.go`](https://github.com/rancher/rancher/blob/v2.16.0/pkg/oidc/provider/token.go) (`iss` claim) |
| Discovery document | `response_types_supported: [code]`, `code_challenge_methods_supported: [S256]`, `scopes_supported: [openid, profile, offline_access]`, `id_token_signing_alg_values_supported: [RS256]`. `groups` works but is not listed. | [`configuration.go`](https://github.com/rancher/rancher/blob/v2.16.0/pkg/oidc/provider/configuration.go) |
| PKCE | A `code_challenge_method` that is missing or not `S256` is redirected back with `invalid_request` and `challenge_method not supported, only S256 is supported`; an empty `code_challenge` with `missing code_challenge`. Same in v2.12.17, v2.15.5 and v2.16.0. | [`authorize.go`](https://github.com/rancher/rancher/blob/v2.16.0/pkg/oidc/provider/authorize.go) |
| Client authentication | The token endpoint requires `client_secret`, by HTTP Basic or in the form body, before it checks the PKCE verifier. No client type skips it. | [`token.go`](https://github.com/rancher/rancher/blob/v2.16.0/pkg/oidc/provider/token.go) (`isValidClientSecret`) |
| Scopes | Without `spec.scopes`, a client may request `openid`, `profile`, `offline_access`. With `spec.scopes` (v2.14 and later), only the listed scopes; any other is redirected back with `invalid_scope`. | [`authorize.go`](https://github.com/rancher/rancher/blob/v2.16.0/pkg/oidc/provider/authorize.go) (`validateScopes`), [`oidc_provider_types.go`](https://github.com/rancher/rancher/blob/v2.16.0/pkg/apis/management.cattle.io/v3/oidc_provider_types.go) |
| `groups` claim | v2.14 and later: in the ID token and `/oidc/userinfo` only when `groups` was requested. Values are the user's group principal names for the auth configuration used at login, for example `github_team://<id>` or `github_org://<id>`. In v2.13 the claim was added whenever the user had groups. | [`token.go`](https://github.com/rancher/rancher/blob/v2.16.0/pkg/oidc/provider/token.go), [`groups.go`](https://github.com/rancher/rancher/blob/v2.16.0/pkg/oidc/provider/groups.go), [`userinfo.go`](https://github.com/rancher/rancher/blob/v2.16.0/pkg/oidc/provider/userinfo.go) |
| Other claims | `sub` (Rancher user ID), `name` (display name, with `profile`), `config_name`, `auth_provider` (deprecated), `aud` (client ID). No `email` or `preferred_username`. | [`token.go`](https://github.com/rancher/rancher/blob/v2.16.0/pkg/oidc/provider/token.go) (`createIDToken`) |
| Client identity | Rancher generates `status.clientID` and a Secret `cattle-oidc-client-secrets/<clientID>` with key `client-secret-1`. Deleting and recreating the `OIDCClient` generates a new client ID. | [Rancher documentation](https://documentation.suse.com/cloudnative/rancher-manager/v2.16/en/rancher-admin/users/authn-and-authz/configure-oidc-provider.html); [`controller.go`](https://github.com/rancher/rancher/blob/v2.16.0/pkg/controllers/management/oidcprovider/controller.go) |
| `OIDCClient` spec | `description`, `redirectURIs`, `scopes`, `tokenExpirationSeconds` and `refreshTokenExpirationSeconds`. The two expirations are required; v2.15 and later default them to 3600 and 86400. | [`oidc_provider_types.go`](https://github.com/rancher/rancher/blob/v2.16.0/pkg/apis/management.cattle.io/v3/oidc_provider_types.go) |
| UI | **Users & Authentication**, then **OIDC Apps**, then **Add Application**. The form has no field for `scopes`, which can be set only with kubectl or **Edit YAML**. | [rancher/dashboard form](https://github.com/rancher/dashboard/blob/master/shell/edit/management.cattle.io.oidcclient.vue) |
| CORS | The middleware sets `Access-Control-Allow-Origin` only when the request URL's host equals a registered redirect URI's host, and then to the whole redirect URI, not an origin. Browsers cannot use it. | [`provider.go`](https://github.com/rancher/rancher/blob/v2.16.0/pkg/oidc/provider/provider.go) (`middleware`) |

## Known errors

| Symptom | Cause | Fix |
| --- | --- | --- |
| `challenge_method not supported, only S256 is supported` ([`authorize.go`](https://github.com/rancher/rancher/blob/v2.16.0/pkg/oidc/provider/authorize.go)) | The request had no PKCE challenge, or a `plain` one. | Put Dex between the app and Rancher, with `pkceChallenge: S256`. |
| `missing code_challenge` ([`authorize.go`](https://github.com/rancher/rancher/blob/v2.16.0/pkg/oidc/provider/authorize.go)) | `code_challenge_method=S256` came without a challenge. | Fix the client that built the request. |
| `invalid scope: groups` ([`authorize.go`](https://github.com/rancher/rancher/blob/v2.16.0/pkg/oidc/provider/authorize.go)) | The `OIDCClient` does not list `groups` in `spec.scopes`. | Add `openid`, `profile` and `groups` to `spec.scopes`. |
| `redirect_uri is not registered` ([`authorize.go`](https://github.com/rancher/rancher/blob/v2.16.0/pkg/oidc/provider/authorize.go)) | Dex's callback differs from `spec.redirectURIs`. | Make both `https://dex.example.com/callback`. |
| `invalid client_secret` ([`token.go`](https://github.com/rancher/rancher/blob/v2.16.0/pkg/oidc/provider/token.go)); Dex logs `failed to get token` | The client secret is wrong, missing or rotated, or Dex has not restarted since it changed. | Copy the secret again and restart Dex. |

## Sources

- Rancher OIDC provider documentation: https://documentation.suse.com/cloudnative/rancher-manager/v2.16/en/rancher-admin/users/authn-and-authz/configure-oidc-provider.html
- Rancher OIDC provider source, v2.16.0: https://github.com/rancher/rancher/tree/v2.16.0/pkg/oidc/provider
- Rancher OIDC provider package in v2.12.0: https://github.com/rancher/rancher/tree/v2.12.0/pkg/oidc/provider
- Rancher `OIDCClient` type, v2.16.0: https://github.com/rancher/rancher/blob/v2.16.0/pkg/apis/management.cattle.io/v3/oidc_provider_types.go
- Rancher OIDC client controller, v2.16.0: https://github.com/rancher/rancher/blob/v2.16.0/pkg/controllers/management/oidcprovider/controller.go
- Rancher feature flags, v2.16.0: https://github.com/rancher/rancher/blob/v2.16.0/pkg/features/feature.go
- Rancher dashboard OIDC client form: https://github.com/rancher/dashboard/blob/master/shell/edit/management.cattle.io.oidcclient.vue

## Constraints

- Rancher 2.14 or later for `spec.scopes`, which the `groups` claim needs.
- The `oidc-provider` feature flag must be active (**Global Settings**, then **Feature Flags**). It is on by default only in Rancher Prime.
- Every client must send an S256 challenge and keep a client secret.
- `OIDCClient` resources live only on Rancher's management cluster (`local`).
