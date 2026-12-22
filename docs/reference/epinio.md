<!--
owner: Krumware platform engineering
version: 0.1.0
last_updated: 2026-12-22
docs_standard: STD-010
docs_standard_version: 0.0.1
-->

# Epinio

Epinio is an application platform for Kubernetes whose chart deploys a Dex of its own. For why it goes through Dex this way, see [Shared and per-app Dex](../explanation/shared-and-per-app-dex.md). The steps are in [How to share one Dex between NeuVector, OpenEverest and Epinio](../how-to/share-one-dex-between-neuvector-openeverest-and-epinio.md), and the files in [`manifests/shared-dex/`](../../manifests/shared-dex).

## OIDC behavior

Checked against Epinio 1.14.5.

| Property | Behavior |
| --- | --- |
| Client type | Its own Dex, deployed by its chart |
| PKCE from the app | Not applicable |
| CORS on the issuer | Its Dex allows the Rancher URL only, and the chart refuses `web` in `dex.extraConfig` |
| Groups | `dex.rolesMapping` by connector ID and group ID |
| Server-side issuer requests | Its own Dex, in-cluster |
| Source | [`templates/dex.yaml`](https://github.com/epinio/helm-charts/blob/main/chart/epinio/templates/dex.yaml) |

## Sources

- Epinio Helm chart: https://github.com/epinio/helm-charts

## Constraints

- The chart refuses a `web` key in `dex.extraConfig`, so Epinio's Dex cannot serve browser apps on other origins.
- Without `staticPasswords: []` and `enablePasswordDB: false`, the chart adds two local users with a known password.
