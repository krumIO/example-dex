<!--
owner: Krumware platform engineering
version: 0.1.0
last_updated: 2026-12-22
docs_standard: STD-010
docs_standard_version: 0.0.1
-->

# Shared and per-app Dex

Should several apps share one Dex, or should each have its own? This page supports [How to share one Dex between NeuVector, OpenEverest and Epinio](../how-to/share-one-dex-between-neuvector-openeverest-and-epinio.md). The [NeuVector](../how-to/sign-in-to-neuvector-with-rancher-through-dex.md) and [OpenEverest](../how-to/sign-in-to-openeverest-with-rancher-through-dex.md) guides give each app its own.

## Failures and changes

Users get single sign-on across apps either way, from their Rancher session: Dex keeps no browser session of its own by default ([`set.go`](https://github.com/dexidp/dex/blob/v2.46.1/pkg/featureflags/set.go)), so it sends each login to Rancher, which recognizes the signed-in user. A shared Dex means one `OIDCClient` and one secret to rotate, but one Dex outage stops logins to every app. It fits a cluster run by one platform team. A Dex per app fits apps run by different teams, or an app that must keep working while another app's Dex is changed.

## Epinio's own Dex

Epinio's own Dex is a poor shared Dex. Its chart writes `web.allowedOrigins` from the Rancher URL only and refuses a `web` key in `dex.extraConfig` ([`templates/dex.yaml`](https://github.com/epinio/helm-charts/blob/main/chart/epinio/templates/dex.yaml)), so browser apps such as OpenEverest cannot get CORS headers from it. Confidential clients such as NeuVector could use it through `dex.extraStaticClients`, but every change then goes through Epinio's chart and restarts Epinio's logins.

## Comparison

| Aspect | One shared Dex | One Dex per app |
| --- | --- | --- |
| Rancher `OIDCClient` resources and secrets to rotate | One | One per app |
| Upstream change (for example Google instead of Rancher) | One configuration | Every Dex |
| Effect of a Dex outage or a bad change | Every app's login stops | One app's login stops |
| Restarts | Each client change restarts the shared Dex, for all apps | Each Dex restarts alone |
| Storage and RBAC | `kubernetes` storage for two replicas: CRDs and a ClusterRole | `memory`, one replica, no Kubernetes API access |
| Configuration owner | One values file that several app teams change | Each app's team |

## Sources

- Dex feature flags, v2.46.1: https://github.com/dexidp/dex/blob/v2.46.1/pkg/featureflags/set.go
- Epinio Helm chart, `templates/dex.yaml`: https://github.com/epinio/helm-charts/blob/main/chart/epinio/templates/dex.yaml

## Related pages

- [How to share one Dex between NeuVector, OpenEverest and Epinio](../how-to/share-one-dex-between-neuvector-openeverest-and-epinio.md)
- [Dex between Rancher and apps](dex-between-rancher-and-apps.md)
- [Dex](../reference/dex.md)
