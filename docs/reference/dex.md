<!--
owner: Krumware platform engineering
version: 0.1.0
last_updated: 2026-12-22
docs_standard: STD-010
docs_standard_version: 0.0.1
-->

# Dex

Dex is an OpenID Connect provider that signs users in through a connector to another identity provider and issues its own tokens. For its place between Rancher and an app, see [Dex between Rancher and apps](../explanation/dex-between-rancher-and-apps.md). To install it, see [How to deploy Dex from Rancher Apps](../how-to/deploy-dex-from-rancher-apps.md).

The tables cover the settings this repository uses, checked against Dex v2.46.1.

Contents: [Files](#files) · [Values](#values) · [Connector values](#connector-values) · [Google connector values](#google-connector-values) · [Environment variables](#environment-variables) · [Known errors](#known-errors) · [Sources](#sources) · [Constraints](#constraints)

## Files

| Path | Content |
| --- | --- |
| [`manifests/rancher-apps/values.yaml`](../../manifests/rancher-apps/values.yaml) | Rancher as the upstream, with the test client only |
| [`manifests/rancher-apps/private-ca-values.yaml`](../../manifests/rancher-apps/private-ca-values.yaml) | An addition to it, for a Rancher with a private CA |
| [`manifests/fleet/dex/values.yaml`](../../manifests/fleet/dex/values.yaml) | The same values, in a Fleet bundle |
| [`manifests/rancher-upstream/values.yaml`](../../manifests/rancher-upstream/values.yaml) | Rancher as the upstream, with a confidential and a public app client |
| [`manifests/neuvector/dex/values.yaml`](../../manifests/neuvector/dex/values.yaml) | A Dex for NeuVector |
| [`manifests/openeverest/dex-values.yaml`](../../manifests/openeverest/dex-values.yaml) | A Dex for OpenEverest |
| [`manifests/shared-dex/dex-values.yaml`](../../manifests/shared-dex/dex-values.yaml) | One Dex for three apps, with `kubernetes` storage |
| [`manifests/google-workspace/dex-values.yaml`](../../manifests/google-workspace/dex-values.yaml) | Google Workspace as the upstream |
| [`manifests/first-login/dex.yaml`](../../manifests/first-login/dex.yaml) | The tutorial's Dex, run in podman |

## Values

| Value | Type | Default | Description |
| --- | --- | --- | --- |
| `storage.type` | string | none, required | `memory` keeps state in the process, and each replica has its own signing keys. `kubernetes` uses custom resources shared by the replicas; Dex creates the CRDs at start ([documentation](https://dexidp.io/docs/configuration/storage/)). |
| `staticClients[]` | list | empty | `id` and `name` are required. `secretEnv` reads the secret from the environment, and `public: true` needs none. `redirectURIs` must match exactly; a public client with none may use loopback URIs. Also `postLogoutRedirectURIs` and `allowedConnectors` ([`storage.go`](https://github.com/dexidp/dex/blob/v2.46.1/storage/storage.go), [`config.yaml.dist`](https://github.com/dexidp/dex/blob/v2.46.1/config.yaml.dist)). |
| `web.allowedOrigins` | list | empty | Origins that get CORS headers on the discovery, token, keys and userinfo endpoints ([`router.go`](https://github.com/dexidp/dex/blob/v2.46.1/server/router/router.go)). |
| `web.allowedHeaders` | list | empty | Request headers allowed besides Accept, Accept-Language, Content-Language and Origin. A preflight that asks for any other header gets 403 ([`router.go`](https://github.com/dexidp/dex/blob/v2.46.1/server/router/router.go)). |

## Connector values

Settings of the `oidc` connector, under `connectors[].config`. `redirectURI` and `promptType` apply to the `google` connector too.

| Value | Type | Default | Description |
| --- | --- | --- | --- |
| `redirectURI` | string | none, required | Must equal the issuer followed by `/callback`, or the login fails with `expected callback URL ... did not match the URL in the config` ([`oidc.go`](https://github.com/dexidp/dex/blob/v2.46.1/connector/oidc/oidc.go)). |
| `pkceChallenge` | string | empty | `S256` or `plain`. When empty, Dex picks `S256`, then `plain`, from the upstream's `code_challenge_methods_supported`. For a method the upstream does not list, Dex logs a warning and still sends it. Available since v2.45.0 ([`oidc.go`](https://github.com/dexidp/dex/blob/v2.46.1/connector/oidc/oidc.go)). |
| `scopes` | list | `profile`, `email` | Dex always adds `openid` first ([`oidc.go`](https://github.com/dexidp/dex/blob/v2.46.1/connector/oidc/oidc.go)). |
| `insecureEnableGroups` | boolean | `false` | Read the upstream's `groups` claim ([`oidc.go`](https://github.com/dexidp/dex/blob/v2.46.1/connector/oidc/oidc.go)). |
| `getUserInfo` | boolean | `false` | Merge claims from the userinfo endpoint ([`oidc.go`](https://github.com/dexidp/dex/blob/v2.46.1/connector/oidc/oidc.go)). |
| `claimMapping.email` | string | `email` | Claim to read the email from when `email` is absent. With the `email` scope, a missing email claim is an error (`missing email claim`); without it, it is not ([`oidc.go`](https://github.com/dexidp/dex/blob/v2.46.1/connector/oidc/oidc.go)). |
| `promptType` | string | `consent` | Sent as `prompt` only when the client asked for `offline_access` ([`oidc.go`](https://github.com/dexidp/dex/blob/v2.46.1/connector/oidc/oidc.go), [`google.go`](https://github.com/dexidp/dex/blob/v2.46.1/connector/google/google.go)). |

## Google connector values

| Value | Type | Default | Description |
| --- | --- | --- | --- |
| `hostedDomains` | list | empty | Only accounts whose `hd` claim is listed may sign in. The first entry goes to Google as the `hd` hint ([`google.go`](https://github.com/dexidp/dex/blob/v2.46.1/connector/google/google.go)). |
| `serviceAccountFilePath` | string | empty | Service account key (JSON) for the Admin SDK Directory API. When empty, Dex uses Application Default Credentials, which on GCE use the metadata server ([`google.go`](https://github.com/dexidp/dex/blob/v2.46.1/connector/google/google.go)). |
| `domainToAdminEmail` | map | empty | Workspace domain (or `*`) to the user the service account impersonates. Required with `serviceAccountFilePath`. Replaces the deprecated `adminEmail` ([`google.go`](https://github.com/dexidp/dex/blob/v2.46.1/connector/google/google.go), [documentation](https://dexidp.io/docs/connectors/google/)). |
| `groups` | list | empty | Only members of these groups may sign in ([`google.go`](https://github.com/dexidp/dex/blob/v2.46.1/connector/google/google.go)). |
| `fetchTransitiveGroupMembership` | boolean | `false` | Also list the groups that contain the user's groups ([`google.go`](https://github.com/dexidp/dex/blob/v2.46.1/connector/google/google.go)). |

The `groups` claim holds group email addresses. Dex reads them with the scope `https://www.googleapis.com/auth/admin.directory.group.readonly`, only when the client requests `groups`.

## Environment variables

| Value | Type | Default | Description |
| --- | --- | --- | --- |
| `DEX_EXPAND_ENV` | boolean | `true` | Expand `$VAR` in connector configuration from the environment ([`config.go`](https://github.com/dexidp/dex/blob/v2.46.1/cmd/dex/config.go), [`set.go`](https://github.com/dexidp/dex/blob/v2.46.1/pkg/featureflags/set.go)). |
| `DEX_CONTINUE_ON_CONNECTOR_FAILURE` | boolean | `true` | Start if at least one connector opens. When every connector fails, Dex exits ([`set.go`](https://github.com/dexidp/dex/blob/v2.46.1/pkg/featureflags/set.go)). |
| `DEX_CONFIG_DISALLOW_UNKNOWN_FIELDS` | boolean | `false` | Reject unknown configuration keys. The validation runs set it ([`set.go`](https://github.com/dexidp/dex/blob/v2.46.1/pkg/featureflags/set.go)). |

## Known errors

| Symptom | Cause | Fix |
| --- | --- | --- |
| Dex restarts; its log ends with `failed to open all connectors (1/1)` | Dex cannot fetch the upstream's discovery document (DNS, network or certificate), and exits when no connector opens. | Fix name resolution or trust from the Dex pod. For `certificate signed by unknown authority`, see [Rancher with a private CA](../how-to/deploy-dex-from-rancher-apps.md#rancher-with-a-private-ca). |
| `Unregistered redirect_uri.` ([`request.go`](https://github.com/dexidp/dex/blob/v2.46.1/server/authflow/request.go)) | The app's redirect URI is not in its static client's `redirectURIs`. | Copy the URI from the browser's address bar into the values. |
| `Name field is required for a client` ([`serve.go`](https://github.com/dexidp/dex/blob/v2.46.1/cmd/dex/serve.go)) | A static client has no `name`. | Add one. |
| The ID token has no `groups` | The app did not ask for the `groups` scope, the connector lacks `insecureEnableGroups`, or the user has no groups upstream. | Add `groups` to the app's scopes, check the connector, and try a user with groups. |
| The browser console shows a CORS error on `/token` or `/keys` | The app's origin is not in `web.allowedOrigins`, or it sends a header not in `web.allowedHeaders`. | Add the origin exactly as the browser shows it (scheme and host, no path), or the header. |

## Sources

- Dex storage: https://dexidp.io/docs/configuration/storage/
- Dex Google connector: https://dexidp.io/docs/connectors/google/
- Dex source, v2.46.1: https://github.com/dexidp/dex/tree/v2.46.1
- Dex pull request 3777, PKCE in the oidc connector: https://github.com/dexidp/dex/pull/3777

## Constraints

- The image's entry point renders the configuration with gomplate into `/tmp`, so `/tmp` must be writable ([`main.go`](https://github.com/dexidp/dex/blob/v2.46.1/cmd/docker-entrypoint/main.go)).
- With `memory` storage, run one replica.
- Dex reads environment variables only at start; restart it after a Secret changes.
