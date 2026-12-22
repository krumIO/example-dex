<!--
owner: Krumware platform engineering
version: 0.1.0
last_updated: 2026-12-22
docs_standard: STD-010
docs_standard_version: 0.0.1
-->

# NeuVector

NeuVector is a container security platform whose console can sign users in through an OpenID Connect provider. For why it goes through Dex this way, see [Dex between Rancher and apps](../explanation/dex-between-rancher-and-apps.md). The steps are in [How to sign in to NeuVector with Rancher through Dex](../how-to/sign-in-to-neuvector-with-rancher-through-dex.md), and the files in [`manifests/neuvector/`](../../manifests/neuvector).

## OIDC behavior

Checked against NeuVector 5.7.0.

| Property | Behavior |
| --- | --- |
| Client type | Confidential, `Client_Secret` |
| PKCE from the app | No: the authorization URL is `cfg.AuthCodeURL(state)`, without a challenge |
| CORS on the issuer | No |
| Groups | `Group_Claim: groups`, `group_mapped_roles` |
| Server-side issuer requests | Discovery, keys and token endpoint, at controller start and at each login; checks `iss` against `Issuer` |
| Source | [`auth.go`](https://github.com/neuvector/neuvector/blob/v5.7.0/share/auth/auth.go); callback path `openId_auth` in [`OpenIdAuthApi.scala`](https://github.com/neuvector/manager/blob/main/admin/src/main/scala/com/neu/api/authentication/OpenIdAuthApi.scala); [`oidcinitcfg.yaml`](https://open-docs.neuvector.com/deploying/production/configmap) |

## Sources

- NeuVector OIDC client, v5.7.0: https://github.com/neuvector/neuvector/blob/v5.7.0/share/auth/auth.go
- NeuVector manager OpenID callback: https://github.com/neuvector/manager/blob/main/admin/src/main/scala/com/neu/api/authentication/OpenIdAuthApi.scala
- NeuVector configuration with ConfigMaps and Secrets: https://open-docs.neuvector.com/deploying/production/configmap

## Constraints

- Rancher 2.15 needs chart `110.0.5+up2.12.0`, and Rancher 2.16 needs `111.0.0+up2.12.0`.
- The controller must reach the issuer at the same URL the browser uses.
