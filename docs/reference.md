<!--
owner: Krumware platform engineering
version: 0.1.0
last_updated: 2026-12-22
docs_standard: STD-007
docs_standard_version: 0.4.0
-->

# Dex and Rancher OIDC reference

This page lists the versions, behaviors and settings that the scenarios rely on, each with the source it was checked against on 2026-12-22, and the shared setup the scenarios refer to. Source links point at release tags where a project has them, so they show the code that shipped; the Rancher dashboard, NeuVector manager, OpenEverest documentation and Epinio chart links point at default branches.

Contents: [Common prerequisites](#common-prerequisites) · [Placeholders](#placeholders) · [Repository layout](#repository-layout) · [Pinned versions](#pinned-versions) · [Rancher OIDC provider](#rancher-oidc-provider) · [Dex settings](#dex-settings) · [App requirements](#app-requirements) · [Google connector](#google-connector) · [Error messages](#error-messages) · [Validation checks](#validation-checks) · [Sources](#sources)

## Common prerequisites

Every scenario that uses Rancher as the upstream provider needs:

- Rancher 2.14 or later, for the `spec.scopes` field and the `groups` claim. The scenarios were written against Rancher 2.15.
- Rancher's `oidc-provider` feature flag active, under **Global Settings > Feature Flags**. It is on by default in Rancher Prime and off by default in community Rancher ([`feature.go`](https://github.com/rancher/rancher/blob/v2.16.0/pkg/features/feature.go)).
- kubectl access to Rancher's management cluster (`local`), where `OIDCClient` resources live, and to the downstream cluster that runs Dex.
- A DNS name for Dex that browsers resolve, served by the downstream cluster's ingress controller with a certificate that browsers and the apps' containers trust.

[Scenario 02](../scenarios/02-deploy-with-fleet) also needs the [External Secrets Operator](https://external-secrets.io) and a `ClusterSecretStore`; the other scenarios show both an `ExternalSecret` and the `kubectl create secret` command that does the same job by hand.

## Placeholders

The manifests use these names, and each one must be replaced before anything is applied.

| Placeholder | Meaning |
| --- | --- |
| `rancher.example.com` | The Rancher server URL. Rancher's issuer is `https://rancher.example.com/oidc`. |
| `dex.example.com` | Dex's host name in scenarios [01](../scenarios/01-deploy-from-rancher-apps), [02](../scenarios/02-deploy-with-fleet), [03](../scenarios/03-rancher-upstream-with-pkce), [06](../scenarios/06-shared-dex) and [07](../scenarios/07-google-workspace). |
| `neuvector-dex.example.com`, `everest-dex.example.com` | The dedicated Dex instances of scenarios [04](../scenarios/04-neuvector) and [05](../scenarios/05-openeverest). |
| `neuvector.example.com`, `everest.example.com` | NeuVector's console and OpenEverest's UI. |
| `apps.example.com` | Epinio's domain: its API at `epinio.apps.example.com`, its own Dex at `auth.apps.example.com`. |
| `github_team://TEAM_ID` | A Rancher group principal; [scenario 03](../scenarios/03-rancher-upstream-with-pkce#4-the-rancher-connector) shows how to list a user's group principals. |
| `secret-store`, `secret-store-write` | The `ClusterSecretStore` names, for reading and for `PushSecret`. |
| `c-xxxxx`, `client-xxxxxxxxxx` | A Rancher cluster ID and a Rancher-generated OIDC client ID. |
| `10.43.0.44`, `10.43.0.45` | Fixed ClusterIPs in RKE2's default service range, for scenarios [04](../scenarios/04-neuvector) and [05](../scenarios/05-openeverest). |

## Repository layout

| Path | Contents |
| --- | --- |
| `docs/reference.md` | This page. |
| `scenarios/01-deploy-from-rancher-apps/` | Rancher Apps: `ClusterRepo`, `Namespace`, `OIDCClient`, values. |
| `scenarios/02-deploy-with-fleet/` | Fleet bundles `dex/`, `secrets/` and `rancher/`, and the GitRepos. |
| `scenarios/03-rancher-upstream-with-pkce/` | Dex configuration with confidential and public clients; optional Rancher CORS route. |
| `scenarios/04-neuvector/` | Fleet-shaped bundles `rancher/`, `dex/`, `neuvector-crd/`, `neuvector/` and `neuvector-config/`. |
| `scenarios/05-openeverest/` | Dex values, OpenEverest values, optional post-render. |
| `scenarios/06-shared-dex/` | One Dex for three apps; Epinio's Dex chained to it. |
| `scenarios/07-google-workspace/` | Google connector with groups. |
| `tools/login-check.py` | Tests a login end to end and prints the ID token's claims. |
| `validation/` | The offline checks behind each scenario's Validation section. |

## Pinned versions

| Component | Version | Notes | Source |
| --- | --- | --- | --- |
| Dex Helm chart | `dex` 0.26.0 from `https://charts.dexidp.io` | appVersion 2.46.0, released 2026-10-08. The values override the image tag. | [chart index](https://charts.dexidp.io/index.yaml) |
| Dex image | `ghcr.io/dexidp/dex:v2.46.1-distroless@sha256:db30f7d5bcc837e8b903209a3783c751f38f480309833ec906010918ff6c4002` | v2.46.1, released 2026-10-21, is v2.46.0 plus a CA bundle fix. User `dex`, UID and GID 1001. | [release](https://github.com/dexidp/dex/releases/tag/v2.46.1) |
| Epinio Helm chart | `epinio` 1.14.5 from `https://epinio.github.io/helm-charts` | Deploys `ghcr.io/epinio/dex:v2.45.1-epinio-pkce`, upstream Dex code: its binary reports `vcs.revision` `c6793dd2` of epinio/dex, whose tree is identical to dexidp/dex `master` at `a4136db3` (2026-03-09), an ancestor of v2.46.0. It includes the `oidc` connector's PKCE support from v2.45.0 ([dexidp/dex#3777](https://github.com/dexidp/dex/pull/3777)). | [chart repository](https://github.com/epinio/helm-charts), [build commit](https://github.com/epinio/dex/commit/c6793dd26f274f220504719a456f2372fce2c5dc) |
| NeuVector chart (Rancher) | `neuvector` and `neuvector-crd` 110.0.5+up2.12.0 for Rancher 2.15; 111.0.0+up2.12.0 for Rancher 2.16 | NeuVector 5.7.0. OCI: `oci://registry.suse.com/rancher/catalog/neuvector`. | [charts.rancher.io index](https://charts.rancher.io/index.yaml) |
| OpenEverest Helm chart | `openeverest` 1.18.0 from `https://openeverest.io/helm-charts/` | OpenEverest 1.18.0. | [chart index](https://openeverest.io/helm-charts/index.yaml) |
| Fleet | v0.16 (Rancher 2.15), v0.17 (Rancher 2.16) | The bundles were packed with the v0.16.5 CLI and deployed by Fleet v0.16.3. | [releases](https://github.com/rancher/fleet/releases), [`fleet.yaml` reference](https://fleet.rancher.io/reference/ref-fleet-yaml) |
| External Secrets API | `external-secrets.io/v1` (`ExternalSecret`), `v1alpha1` (`PushSecret`) | The API versions served by External Secrets 1.x. | [API reference](https://external-secrets.io/latest/api/externalsecret/) |

## Rancher OIDC provider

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
| UI | **Users & Authentication > OIDC Apps > Add Application**. The form has no field for `scopes`, which can be set only with kubectl or **Edit YAML**. | [rancher/dashboard form](https://github.com/rancher/dashboard/blob/master/shell/edit/management.cattle.io.oidcclient.vue) |
| CORS | The middleware sets `Access-Control-Allow-Origin` only when the request URL's host equals a registered redirect URI's host, and then to the whole redirect URI, not an origin. Browsers cannot use it. | [`provider.go`](https://github.com/rancher/rancher/blob/v2.16.0/pkg/oidc/provider/provider.go) (`middleware`) |

## Dex settings

| Setting | Effect | Source |
| --- | --- | --- |
| `connectors[].config.pkceChallenge` (oidc) | `S256` or `plain`. Empty: Dex picks `S256`, then `plain`, from the upstream's `code_challenge_methods_supported`. Set to a method the upstream does not list: Dex logs a warning and still sends it. Available since v2.45.0. | [`oidc.go`](https://github.com/dexidp/dex/blob/v2.46.1/connector/oidc/oidc.go) |
| `connectors[].config.scopes` (oidc) | Dex always prepends `openid`. The default, when empty, is `profile email`. | [`oidc.go`](https://github.com/dexidp/dex/blob/v2.46.1/connector/oidc/oidc.go) |
| `insecureEnableGroups`, `getUserInfo` (oidc) | Read the upstream's `groups` claim; merge claims from the userinfo endpoint. | [`oidc.go`](https://github.com/dexidp/dex/blob/v2.46.1/connector/oidc/oidc.go) |
| `claimMapping.email` (oidc) | Claim to read the email from when `email` is absent. An `email` scope with no email claim is an error (`missing email claim`); without the `email` scope it is not. | [`oidc.go`](https://github.com/dexidp/dex/blob/v2.46.1/connector/oidc/oidc.go) |
| `promptType` (oidc, google) | Sent as `prompt` only when the client asked for `offline_access`. Default `consent`. | [`oidc.go`](https://github.com/dexidp/dex/blob/v2.46.1/connector/oidc/oidc.go), [`google.go`](https://github.com/dexidp/dex/blob/v2.46.1/connector/google/google.go) |
| `redirectURI` (connectors) | Must equal the issuer followed by `/callback`, or the login fails with `expected callback URL ... did not match the URL in the config`. | [`oidc.go`](https://github.com/dexidp/dex/blob/v2.46.1/connector/oidc/oidc.go) |
| `$VAR` in connector config | Expanded from the environment while `DEX_EXPAND_ENV` is true, the default. | [`config.go`](https://github.com/dexidp/dex/blob/v2.46.1/cmd/dex/config.go), [`set.go`](https://github.com/dexidp/dex/blob/v2.46.1/pkg/featureflags/set.go) |
| `staticClients[]` | `id` and `name` are required. `secretEnv` reads the secret from the environment; `public: true` needs no secret; `redirectURIs` must match exactly (a public client with none may use loopback URIs); `postLogoutRedirectURIs`; `allowedConnectors`. | [`storage.go`](https://github.com/dexidp/dex/blob/v2.46.1/storage/storage.go), [`config.yaml.dist`](https://github.com/dexidp/dex/blob/v2.46.1/config.yaml.dist) |
| `web.allowedOrigins`, `web.allowedHeaders` | CORS on the discovery, token, keys and userinfo endpoints for the listed origins. Allowed request headers are Accept, Accept-Language, Content-Language and Origin plus the listed ones; a preflight that asks for any other header gets 403. | [`router.go`](https://github.com/dexidp/dex/blob/v2.46.1/server/router/router.go) (gorilla/handlers CORS) |
| `storage.type` | `memory`: state lives in the process; each replica has its own signing keys. `kubernetes`: custom resources, shared by replicas; Dex creates the CRDs at start. | [Dex storage documentation](https://dexidp.io/docs/configuration/storage/) |
| `DEX_CONTINUE_ON_CONNECTOR_FAILURE` | Default true: Dex starts if at least one connector opens. When every connector fails, Dex exits with `failed to open all connectors (n/n)`. | [`set.go`](https://github.com/dexidp/dex/blob/v2.46.1/pkg/featureflags/set.go); observed in a cluster, [scenario 01](../scenarios/01-deploy-from-rancher-apps#validation) |
| `DEX_CONFIG_DISALLOW_UNKNOWN_FIELDS` | Default false. True rejects unknown configuration keys; the validation runs use it. | [`set.go`](https://github.com/dexidp/dex/blob/v2.46.1/pkg/featureflags/set.go) |
| Image entry point | `docker-entrypoint` renders the configuration file with gomplate into `/tmp` before it starts Dex, so `/tmp` must be writable. | [`main.go`](https://github.com/dexidp/dex/blob/v2.46.1/cmd/docker-entrypoint/main.go) |

## App requirements

| App | Client type | PKCE from the app | CORS on the issuer | Groups | Server-side issuer requests | Source |
| --- | --- | --- | --- | --- | --- | --- |
| NeuVector 5.7.0 | Confidential, `Client_Secret` | No: the authorization URL is `cfg.AuthCodeURL(state)`, without a challenge | No | `Group_Claim: groups`, `group_mapped_roles` | Discovery, keys and token endpoint, at controller start and at each login; checks `iss` against `Issuer` | [`auth.go`](https://github.com/neuvector/neuvector/blob/v5.7.0/share/auth/auth.go); callback path `openId_auth` in [`OpenIdAuthApi.scala`](https://github.com/neuvector/manager/blob/main/admin/src/main/scala/com/neu/api/authentication/OpenIdAuthApi.scala); [`oidcinitcfg.yaml`](https://open-docs.neuvector.com/deploying/production/configmap) |
| OpenEverest 1.18.0 | Public: the settings hold `issuerUrl`, `clientId` and `scopes`, and no secret | Yes | Yes, the UI calls the issuer from the browser | Casbin policy `g, <group>, role:<role>` | Discovery at server start (the server does not start without it), then keys; accepts only ID tokens, at most 5 minutes old, with `aud` equal to `clientId` | [`settings.go`](https://github.com/openeverest/openeverest/blob/v1.18.0/pkg/common/settings.go), [`idtoken.go`](https://github.com/openeverest/openeverest/blob/v1.18.0/pkg/oidc/idtoken.go), [`everest.go`](https://github.com/openeverest/openeverest/blob/v1.18.0/internal/server/everest.go), [SSO documentation](https://github.com/openeverest/everest-doc/blob/main/docs/security/sso_idp_integration.md) |
| Epinio 1.14.5 | Its own Dex, deployed by its chart | Not applicable | Its Dex allows the Rancher URL only, and the chart refuses `web` in `dex.extraConfig` | `dex.rolesMapping` by connector ID and group ID | Its own Dex, in-cluster | [`templates/dex.yaml`](https://github.com/epinio/helm-charts/blob/main/chart/epinio/templates/dex.yaml) |

## Google connector

| Setting | Effect | Source |
| --- | --- | --- |
| `hostedDomains` | Only accounts whose `hd` claim is listed may sign in; the first entry is sent to Google as the `hd` hint. | [`google.go`](https://github.com/dexidp/dex/blob/v2.46.1/connector/google/google.go) |
| `serviceAccountFilePath` | A service account key (JSON) for the Admin SDK Directory API. Without it Dex uses Application Default Credentials, which on GCE use the metadata server. | [`google.go`](https://github.com/dexidp/dex/blob/v2.46.1/connector/google/google.go) |
| `domainToAdminEmail` | Map of Workspace domain (or `*`) to the user the service account impersonates. Required with `serviceAccountFilePath`. Replaces the deprecated `adminEmail`. | [`google.go`](https://github.com/dexidp/dex/blob/v2.46.1/connector/google/google.go), [Dex documentation](https://dexidp.io/docs/connectors/google/) |
| `groups` | Only members of these groups may sign in. | [`google.go`](https://github.com/dexidp/dex/blob/v2.46.1/connector/google/google.go) |
| `fetchTransitiveGroupMembership` | Also list the groups that contain the user's groups. | [`google.go`](https://github.com/dexidp/dex/blob/v2.46.1/connector/google/google.go) |
| Groups claim | Group email addresses, read with the scope `https://www.googleapis.com/auth/admin.directory.group.readonly`, only when the client requests `groups`. | [`google.go`](https://github.com/dexidp/dex/blob/v2.46.1/connector/google/google.go) |

## Error messages

| Message | Source component | Meaning | Source |
| --- | --- | --- | --- |
| `challenge_method not supported, only S256 is supported` | Rancher `/oidc/authorize` | The request had no PKCE challenge, or a `plain` one. | [`authorize.go`](https://github.com/rancher/rancher/blob/v2.16.0/pkg/oidc/provider/authorize.go) |
| `missing code_challenge` | Rancher `/oidc/authorize` | `code_challenge_method=S256` without a challenge. | [`authorize.go`](https://github.com/rancher/rancher/blob/v2.16.0/pkg/oidc/provider/authorize.go) |
| `invalid scope: groups` | Rancher `/oidc/authorize` | The `OIDCClient` has no `groups` in `spec.scopes`, or has `spec.scopes` without the requested scope. | [`authorize.go`](https://github.com/rancher/rancher/blob/v2.16.0/pkg/oidc/provider/authorize.go) |
| `redirect_uri is not registered` | Rancher `/oidc/authorize` | Dex's callback URL is missing from `spec.redirectURIs`. | [`authorize.go`](https://github.com/rancher/rancher/blob/v2.16.0/pkg/oidc/provider/authorize.go) |
| `invalid client_secret` | Rancher `/oidc/token` | Wrong, missing or rotated client secret. | [`token.go`](https://github.com/rancher/rancher/blob/v2.16.0/pkg/oidc/provider/token.go) |
| `OpenID Connect code not present` | NeuVector controller | Rancher redirected back without a code, typically because NeuVector sent no PKCE. | [`auth.go`](https://github.com/neuvector/neuvector/blob/v5.7.0/share/auth/auth.go) |
| `failed to open all connectors (1/1)` | Dex at start | Dex cannot reach the upstream's discovery document (DNS, TLS, network); the pod restarts. | observed in a cluster ([scenario 01](../scenarios/01-deploy-from-rancher-apps#validation)) |
| `Unregistered redirect_uri.` | Dex `/auth` | The app's redirect URI is not in its static client's `redirectURIs`. | [`authflow/request.go`](https://github.com/dexidp/dex/blob/v2.46.1/server/authflow/request.go) |
| `Name field is required for a client` | Dex at start | A static client without `name`. | [`serve.go`](https://github.com/dexidp/dex/blob/v2.46.1/cmd/dex/serve.go) |
| `failed to get OIDC provider config` | OpenEverest server at start | The server cannot fetch the issuer's discovery document; it exits. | [`everest.go`](https://github.com/openeverest/openeverest/blob/v1.18.0/internal/server/everest.go) |
| `SSO is disabled because the OIDC settings are invalid` | OpenEverest server at start | The discovery document has no `jwks_uri`, or `clientId` is empty; password login still works. | [`everest.go`](https://github.com/openeverest/openeverest/blob/v1.18.0/internal/server/everest.go) |

## Validation checks

This table lists what [`validation/validate.sh`](../validation/validate.sh) checks and what each check proves. [`validation/README.md`](../validation/README.md) explains how to run it.

| Check | Evidence |
| --- | --- |
| `helm template` with each Dex values file | The values render with chart 0.26.0; the image is pinned by digest; the pod has the `restricted` security settings (`runAsNonRoot`, `RuntimeDefault` seccomp, no privilege escalation, all capabilities dropped, allowed volume types). |
| `helm template` of NeuVector, OpenEverest and Epinio | Those values render with the pinned chart versions and produce the settings the scenarios rely on (`everest-settings`, `everest-rbac`, Epinio's `dex-config` connector). |
| `kustomize build` over chart output | The `hostAliases` post-renders of scenarios [04](../scenarios/04-neuvector) and [05](../scenarios/05-openeverest) apply to the right Deployments, arranged the way [Fleet arranges them](https://github.com/rancher/fleet/tree/v0.16.5/internal/helmdeployer) (`fleet-manifests.yaml` first in `resources`). |
| `fleet apply -o -` | Each `fleet.yaml` parses and packs into a bundle. |
| `kubectl apply --dry-run=client` | Each plain manifest is valid for the API versions a cluster serves (only with `KUBE_CONTEXT`). |
| `dex serve` in podman | Each configuration, as the chart renders it, starts under the pod's restrictions (UID 1001, read-only root filesystem with `/tmp` writable, no capabilities), with connector failures and unknown configuration keys made fatal. The discovery document names the expected issuer and endpoints. |
| Logins with [`e2e_login.py`](../validation/e2e_login.py) | A full authorization code flow through each scenario's Dex and its clients: confidential without PKCE, public with PKCE, Dex sending S256 upstream, groups in the ID token, and the Epinio chain through two Dex instances. |
| CORS requests | Dex answers the listed browser origins only, including a token endpoint preflight. |

To run a scenario's configuration in podman, the script changes three things and nothing else: the issuer and callback host names become `127.0.0.1` addresses, Rancher's issuer becomes the stand-in described in the [README](../README.md#validation), and `kubernetes` storage becomes `memory`.

## Sources

- Dex pull request 3777, PKCE in the oidc connector: https://github.com/dexidp/dex/pull/3777
- Dex releases: https://github.com/dexidp/dex/releases
- Dex Google connector: https://dexidp.io/docs/connectors/google/
- Dex storage: https://dexidp.io/docs/configuration/storage/
- Rancher `OIDCClient` type, v2.16.0: https://github.com/rancher/rancher/blob/v2.16.0/pkg/apis/management.cattle.io/v3/oidc_provider_types.go
- Rancher feature flags, v2.16.0: https://github.com/rancher/rancher/blob/v2.16.0/pkg/features/feature.go
- Rancher OIDC provider documentation: https://documentation.suse.com/cloudnative/rancher-manager/v2.16/en/rancher-admin/users/authn-and-authz/configure-oidc-provider.html
- Rancher dashboard OIDC client form: https://github.com/rancher/dashboard/blob/master/shell/edit/management.cattle.io.oidcclient.vue
- NeuVector v5.7.0 OIDC client: https://github.com/neuvector/neuvector/blob/v5.7.0/share/auth/auth.go
- NeuVector manager OpenID callback: https://github.com/neuvector/manager/blob/main/admin/src/main/scala/com/neu/api/authentication/OpenIdAuthApi.scala
- NeuVector configuration with ConfigMaps and Secrets: https://open-docs.neuvector.com/deploying/production/configmap
- OpenEverest SSO documentation: https://github.com/openeverest/everest-doc/blob/main/docs/security/sso_idp_integration.md
- Epinio Helm chart: https://github.com/epinio/helm-charts
- Epinio's Dex fork: https://github.com/epinio/dex
- Fleet `fleet.yaml` reference: https://fleet.rancher.io/reference/ref-fleet-yaml
- Fleet Helm post-render and raw manifests, v0.16.5: https://github.com/rancher/fleet/tree/v0.16.5/internal/helmdeployer
- Dex chart index: https://charts.dexidp.io/index.yaml
- Dex v2.46.1 release: https://github.com/dexidp/dex/releases/tag/v2.46.1
- Rancher charts index: https://charts.rancher.io/index.yaml
- OpenEverest chart index: https://openeverest.io/helm-charts/index.yaml
- Fleet releases: https://github.com/rancher/fleet/releases
- External Secrets API reference: https://external-secrets.io/latest/api/externalsecret/
- Epinio's Dex build commit: https://github.com/epinio/dex/commit/c6793dd26f274f220504719a456f2372fce2c5dc
- Rancher OIDC client controller, v2.16.0: https://github.com/rancher/rancher/blob/v2.16.0/pkg/controllers/management/oidcprovider/controller.go
- Rancher OIDC provider package in v2.12.0: https://github.com/rancher/rancher/tree/v2.12.0/pkg/oidc/provider
- Dex `authflow/request.go` and `serve.go`, v2.46.1: https://github.com/dexidp/dex/blob/v2.46.1/server/authflow/request.go, https://github.com/dexidp/dex/blob/v2.46.1/cmd/dex/serve.go
