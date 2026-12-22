---
owner: Krumware platform engineering
version: 0.1.0
last_updated: 2026-12-22
---

# Reference

Versions, behaviors and settings that the scenarios rely on, each with the source it was checked against on 2026-12-22. Source links point at release tags, so they show the code that shipped.

Contents: [Pinned versions](#pinned-versions) · [Rancher OIDC provider](#rancher-oidc-provider) · [Dex settings](#dex-settings) · [App requirements](#app-requirements) · [Google connector](#google-connector) · [Error messages](#error-messages) · [Sources](#sources)

## Pinned versions

| Component | Version | Notes |
| --- | --- | --- |
| Dex Helm chart | `dex` 0.26.0 from `https://charts.dexidp.io` | appVersion 2.46.0, released 2026-10-08. The values override the image tag. |
| Dex image | `ghcr.io/dexidp/dex:v2.46.1-distroless@sha256:db30f7d5bcc837e8b903209a3783c751f38f480309833ec906010918ff6c4002` | v2.46.1, released 2026-10-21: v2.46.0 plus a CA bundle fix. User `dex`, UID and GID 1001. |
| Epinio Helm chart | `epinio` 1.14.5 from `https://epinio.github.io/helm-charts` | Deploys `ghcr.io/epinio/dex:v2.45.1-epinio-pkce`. |
| NeuVector chart (Rancher) | `neuvector` and `neuvector-crd` 110.0.5+up2.12.0 for Rancher 2.15; 111.0.0+up2.12.0 for Rancher 2.16 | NeuVector 5.7.0. OCI: `oci://registry.suse.com/rancher/catalog/neuvector`. |
| OpenEverest Helm chart | `openeverest` 1.18.0 from `https://openeverest.io/helm-charts/` | OpenEverest 1.18.0. |
| Fleet | v0.16 (Rancher 2.15), v0.17 (Rancher 2.16) | The bundles were packed with the v0.16.5 CLI and deployed by Fleet v0.16.3. |
| External Secrets API | `external-secrets.io/v1` (`ExternalSecret`), `v1alpha1` (`PushSecret`) | The API versions served by External Secrets 1.x. |

Epinio's Dex image is upstream Dex code. Its binary reports `vcs.revision` `c6793dd2` of `github.com/epinio/dex`, a merge whose tree is identical to dexidp/dex `master` at `a4136db3` (2026-03-09), and that commit is an ancestor of Dex v2.46.0. It therefore contains Dex's oidc connector PKCE support, which first shipped in v2.45.0 ([dexidp/dex#3777](https://github.com/dexidp/dex/pull/3777)).

## Rancher OIDC provider

| Behavior | Detail | Source |
| --- | --- | --- |
| Availability | Rancher 2.12 and later. Feature flag `oidc-provider`, on by default only in Rancher Prime. | `pkg/oidc/provider` first appears in v2.12.0; `pkg/features/feature.go` |
| Issuer | `https://<rancher>/oidc`. Endpoints `/oidc/authorize`, `/oidc/token`, `/oidc/userinfo`, `/oidc/.well-known/jwks.json`. | `provider.go`, `token.go` (`iss` claim) |
| Discovery document | `response_types_supported: [code]`, `code_challenge_methods_supported: [S256]`, `scopes_supported: [openid, profile, offline_access]`, `id_token_signing_alg_values_supported: [RS256]`. `groups` works but is not listed. | `configuration.go` |
| PKCE | `code_challenge_method` other than `S256`, absent included, is redirected back with `invalid_request` and `challenge_method not supported, only S256 is supported`; an empty `code_challenge` with `missing code_challenge`. Same in v2.12.17, v2.15.5 and v2.16.0. | `authorize.go` |
| Client authentication | The token endpoint requires `client_secret`, by HTTP Basic or in the form body, before it checks the PKCE verifier. No client type skips it. | `token.go` (`isValidClientSecret`) |
| Scopes | Without `spec.scopes`, a client may request `openid`, `profile`, `offline_access`. With `spec.scopes` (v2.14 and later), only the listed scopes; any other is redirected back with `invalid_scope`. | `authorize.go` (`validateScopes`), `oidc_provider_types.go` |
| `groups` claim | v2.14 and later: in the ID token and `/oidc/userinfo` only when `groups` was requested. Values are the user's group principal names for the auth configuration used at login, for example `github_team://<id>` or `github_org://<id>`. In v2.13 the claim was added whenever the user had groups. | `token.go`, `groups.go`, `userinfo.go` |
| Other claims | `sub` (Rancher user ID), `name` (display name, with `profile`), `config_name`, `auth_provider` (deprecated), `aud` (client ID). No `email` or `preferred_username`. | `token.go` (`createIDToken`) |
| Client identity | Rancher generates `status.clientID` and a Secret `cattle-oidc-client-secrets/<clientID>` with key `client-secret-1`. Deleting and recreating the `OIDCClient` generates a new client ID. | Rancher OIDC provider documentation |
| `OIDCClient` spec | `description`, `redirectURIs`, `scopes`, `tokenExpirationSeconds` and `refreshTokenExpirationSeconds`. The two expirations are required; v2.15 and later default them to 3600 and 86400. | `oidc_provider_types.go` |
| UI | **Users & Authentication > OIDC Apps > Add Application**. The form has no field for `scopes`; set them with kubectl or **Edit YAML**. | rancher/dashboard `shell/edit/management.cattle.io.oidcclient.vue` |
| CORS | The middleware sets `Access-Control-Allow-Origin` only when the request URL's host equals a registered redirect URI's host, and then to the whole redirect URI, not an origin. Browsers cannot use it. | `provider.go` (`middleware`) |

## Dex settings

| Setting | Effect | Source |
| --- | --- | --- |
| `connectors[].config.pkceChallenge` (oidc) | `S256` or `plain`. Empty: Dex picks `S256`, then `plain`, from the upstream's `code_challenge_methods_supported`. Set to a method the upstream does not list: Dex logs a warning and still sends it. Available since v2.45.0. | `connector/oidc/oidc.go` |
| `connectors[].config.scopes` (oidc) | Dex always prepends `openid`. The default, when empty, is `profile email`. | `connector/oidc/oidc.go` |
| `insecureEnableGroups`, `getUserInfo` (oidc) | Read the upstream's `groups` claim; merge claims from the userinfo endpoint. | `connector/oidc/oidc.go` |
| `claimMapping.email` (oidc) | Claim to read the email from when `email` is absent. An `email` scope with no email claim is an error (`missing email claim`); without the `email` scope it is not. | `connector/oidc/oidc.go` |
| `promptType` (oidc, google) | Sent as `prompt` only when the client asked for `offline_access`. Default `consent`. | `connector/oidc/oidc.go`, `connector/google/google.go` |
| `redirectURI` (connectors) | Must equal the issuer followed by `/callback`, or the login fails with `expected callback URL ... did not match the URL in the config`. | `connector/oidc/oidc.go` |
| `$VAR` in connector config | Expanded from the environment while `DEX_EXPAND_ENV` is true, the default. | `cmd/dex/config.go`, `pkg/featureflags/set.go` |
| `staticClients[]` | `id` and `name` are required. `secretEnv` reads the secret from the environment; `public: true` needs no secret; `redirectURIs` must match exactly (a public client with none may use loopback URIs); `postLogoutRedirectURIs`; `allowedConnectors`. | `storage/storage.go`, `config.yaml.dist` |
| `web.allowedOrigins`, `web.allowedHeaders` | CORS on the discovery, token, keys and userinfo endpoints for the listed origins. Allowed request headers are Accept, Accept-Language, Content-Language and Origin plus the listed ones; a preflight that asks for any other header gets 403. | `server/router/router.go` (gorilla/handlers CORS) |
| `storage.type` | `memory`: state lives in the process; each replica has its own signing keys. `kubernetes`: custom resources, shared by replicas; Dex creates the CRDs at start. | Dex storage documentation |
| `DEX_CONTINUE_ON_CONNECTOR_FAILURE` | Default true: Dex starts if at least one connector opens. When every connector fails, Dex exits with `failed to open all connectors (n/n)`. | `pkg/featureflags/set.go`; observed in a cluster, scenario 01 |
| `DEX_CONFIG_DISALLOW_UNKNOWN_FIELDS` | Default false. True rejects unknown configuration keys; the validation runs use it. | `pkg/featureflags/set.go` |
| Image entry point | `docker-entrypoint` renders the configuration file with gomplate into `/tmp` before it starts Dex, so `/tmp` must be writable. | `cmd/docker-entrypoint/main.go` |

## App requirements

| App | Client type | PKCE from the app | CORS on the issuer | Groups | The app's server fetches from the issuer |
| --- | --- | --- | --- | --- | --- |
| NeuVector 5.7.0 | Confidential, `Client_Secret` | No | No | `Group_Claim: groups`, `group_mapped_roles` | Discovery, keys and token endpoint, at controller start and at each login; checks `iss` against `Issuer` |
| OpenEverest 1.18.0 | Public | Yes | Yes, the UI calls the issuer from the browser | Casbin policy `g, <group>, role:<role>` | Discovery at server start (the server does not start without it), then keys; accepts only ID tokens, at most 5 minutes old, with `aud` equal to `clientId` |
| Epinio 1.14.5 | Its own Dex, deployed by its chart | Not applicable | Its Dex allows the Rancher URL only | `dex.rolesMapping` by connector ID and group ID | Its own Dex, in-cluster |

Sources: NeuVector `share/auth/auth.go` (v5.7.0) builds the authorization URL with `cfg.AuthCodeURL(state)`, without a code challenge, and logs `OpenID Connect code not present` when the callback has no code; the console's callback path is `openId_auth` (neuvector/manager). OpenEverest `pkg/common/settings.go` (`issuerUrl`, `clientId`, `scopes`, and no secret) and `pkg/oidc/idtoken.go` (v1.18.0). Epinio chart `templates/dex.yaml` (1.14.5) renders `web.allowedOrigins` from the Rancher URL and refuses `web` in `dex.extraConfig`.

## Google connector

| Setting | Effect |
| --- | --- |
| `hostedDomains` | Only accounts whose `hd` claim is listed may sign in; the first entry is sent to Google as the `hd` hint. |
| `serviceAccountFilePath` | A service account key (JSON) for the Admin SDK Directory API. Without it Dex uses Application Default Credentials, which on GCE use the metadata server. |
| `domainToAdminEmail` | Map of Workspace domain (or `*`) to the user the service account impersonates. Required with `serviceAccountFilePath`. Replaces the deprecated `adminEmail`. |
| `groups` | Only members of these groups may sign in. |
| `fetchTransitiveGroupMembership` | Also list the groups that contain the user's groups. |
| Groups claim | Group email addresses, read with the scope `https://www.googleapis.com/auth/admin.directory.group.readonly`, only when the client requests `groups`. |

Source: `connector/google/google.go` (v2.46.1) and Dex's Google connector documentation.

## Error messages

| Message | Emitted by | Meaning |
| --- | --- | --- |
| `challenge_method not supported, only S256 is supported` | Rancher `/oidc/authorize` | The request had no PKCE challenge, or a `plain` one. |
| `missing code_challenge` | Rancher `/oidc/authorize` | `code_challenge_method=S256` without a challenge. |
| `invalid scope: groups` | Rancher `/oidc/authorize` | The `OIDCClient` has no `groups` in `spec.scopes`, or has `spec.scopes` without the requested scope. |
| `redirect_uri is not registered` | Rancher `/oidc/authorize` | Dex's callback URL is missing from `spec.redirectURIs`. |
| `invalid client_secret` | Rancher `/oidc/token` | Wrong, missing or rotated client secret. |
| `OpenID Connect code not present` | NeuVector controller | Rancher redirected back without a code, typically because NeuVector sent no PKCE. |
| `failed to open all connectors (1/1)` | Dex at start | Dex cannot reach the upstream's discovery document (DNS, TLS, network); the pod restarts. |
| `Unregistered redirect_uri.` | Dex `/auth` | The app's redirect URI is not in its static client's `redirectURIs`. |
| `Name field is required for a client` | Dex at start | A static client without `name`. |
| `failed to get OIDC provider config` | OpenEverest server at start | The server cannot fetch the issuer's discovery document; it exits. |
| `SSO is disabled because the OIDC settings are invalid` | OpenEverest server at start | The discovery document has no `jwks_uri`, or `clientId` is empty; password login still works. |

## Sources

- Dex v2.46.1 source: https://github.com/dexidp/dex/tree/v2.46.1 (`connector/oidc/oidc.go`, `connector/google/google.go`, `cmd/dex/config.go`, `cmd/docker-entrypoint/main.go`, `pkg/featureflags/set.go`, `server/router/router.go`, `storage/storage.go`, `config.yaml.dist`)
- Dex pull request 3777, PKCE in the oidc connector: https://github.com/dexidp/dex/pull/3777
- Dex releases: https://github.com/dexidp/dex/releases
- Dex Google connector: https://dexidp.io/docs/connectors/google/
- Dex storage: https://dexidp.io/docs/configuration/storage/
- Rancher v2.16.0 OIDC provider source: https://github.com/rancher/rancher/tree/v2.16.0/pkg/oidc/provider
- Rancher `OIDCClient` type, v2.16.0: https://github.com/rancher/rancher/blob/v2.16.0/pkg/apis/management.cattle.io/v3/oidc_provider_types.go
- Rancher feature flags, v2.16.0: https://github.com/rancher/rancher/blob/v2.16.0/pkg/features/feature.go
- Rancher OIDC provider documentation: https://documentation.suse.com/cloudnative/rancher-manager/v2.16/en/rancher-admin/users/authn-and-authz/configure-oidc-provider.html
- Rancher dashboard OIDC client form: https://github.com/rancher/dashboard/blob/master/shell/edit/management.cattle.io.oidcclient.vue
- NeuVector v5.7.0 OIDC client: https://github.com/neuvector/neuvector/blob/v5.7.0/share/auth/auth.go
- NeuVector manager OpenID callback: https://github.com/neuvector/manager/blob/main/admin/src/main/scala/com/neu/api/authentication/OpenIdAuthApi.scala
- NeuVector configuration with ConfigMaps and Secrets: https://open-docs.neuvector.com/deploying/production/configmap
- OpenEverest v1.18.0 source: https://github.com/openeverest/openeverest/tree/v1.18.0 (`pkg/common/settings.go`, `pkg/oidc/idtoken.go`, `internal/server/everest.go`)
- OpenEverest SSO documentation: https://github.com/openeverest/everest-doc/blob/main/docs/security/sso_idp_integration.md
- Epinio Helm chart: https://github.com/epinio/helm-charts
- Epinio's Dex fork: https://github.com/epinio/dex
- Fleet `fleet.yaml` reference: https://fleet.rancher.io/reference/ref-fleet-yaml
- Fleet Helm post-render and raw manifests, v0.16.5: https://github.com/rancher/fleet/tree/v0.16.5/internal/helmdeployer
