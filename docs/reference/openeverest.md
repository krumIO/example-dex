<!--
owner: Krumware platform engineering
version: 0.1.0
last_updated: 2026-12-22
docs_standard: STD-010
docs_standard_version: 0.0.1
-->

# OpenEverest

OpenEverest is a database platform whose web UI signs users in as a public OpenID Connect client. For why it goes through Dex this way, see [Dex between Rancher and apps](../explanation/dex-between-rancher-and-apps.md). The steps are in [How to sign in to OpenEverest with Rancher through Dex](../how-to/sign-in-to-openeverest-with-rancher-through-dex.md), and the files in [`manifests/openeverest/`](../../manifests/openeverest).

## OIDC behavior

Checked against OpenEverest 1.18.0.

| Property | Behavior |
| --- | --- |
| Client type | Public: the settings hold `issuerUrl`, `clientId` and `scopes`, and no secret |
| PKCE from the app | Yes |
| CORS on the issuer | Yes, the UI calls the issuer from the browser |
| Groups | Casbin policy `g, <group>, role:<role>` |
| Server-side issuer requests | Discovery at server start (the server does not start without it), then keys; accepts only ID tokens, at most 5 minutes old, with `aud` equal to `clientId` |
| Source | [`settings.go`](https://github.com/openeverest/openeverest/blob/v1.18.0/pkg/common/settings.go), [`idtoken.go`](https://github.com/openeverest/openeverest/blob/v1.18.0/pkg/oidc/idtoken.go), [`everest.go`](https://github.com/openeverest/openeverest/blob/v1.18.0/internal/server/everest.go), [SSO documentation](https://github.com/openeverest/everest-doc/blob/main/docs/security/sso_idp_integration.md) |

## Sources

- OpenEverest SSO documentation: https://github.com/openeverest/everest-doc/blob/main/docs/security/sso_idp_integration.md
- OpenEverest source, v1.18.0: https://github.com/openeverest/openeverest/tree/v1.18.0

## Constraints

- The chart applies `server.oidc` and `server.rbac` at install only.
- `everest-server` does not start when it cannot fetch the issuer's discovery document.
