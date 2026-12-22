<!--
owner: Krumware platform engineering
version: 0.1.0
last_updated: 2026-12-22
docs_standard: STD-010
docs_standard_version: 0.0.1
-->

# Placeholders

The names the manifests use for values that differ in every environment. Replace each one before you apply anything; [How to deploy Dex from Rancher Apps](../how-to/deploy-dex-from-rancher-apps.md) shows where.

## Values to replace

| Placeholder | Meaning |
| --- | --- |
| `rancher.example.com` | The Rancher server URL. Rancher's issuer is `https://rancher.example.com/oidc`. |
| `dex.example.com` | Dex's host name in [Rancher Apps](../how-to/deploy-dex-from-rancher-apps.md), [Fleet](../how-to/deploy-dex-with-fleet.md), [Rancher upstream](../how-to/authenticate-apps-with-rancher-through-dex.md), [shared Dex](../how-to/share-one-dex-between-neuvector-openeverest-and-epinio.md) and [Google Workspace](../how-to/sign-in-through-dex-with-google-workspace-and-its-groups.md). |
| `neuvector-dex.example.com`, `everest-dex.example.com` | The dedicated Dex instances of [NeuVector](../how-to/sign-in-to-neuvector-with-rancher-through-dex.md) and [OpenEverest](../how-to/sign-in-to-openeverest-with-rancher-through-dex.md). |
| `neuvector.example.com`, `everest.example.com` | NeuVector's console and OpenEverest's UI. |
| `apps.example.com` | Epinio's domain: its API at `epinio.apps.example.com`, its own Dex at `auth.apps.example.com`. |
| `github_team://TEAM_ID` | A Rancher group principal; [Rancher upstream](../how-to/authenticate-apps-with-rancher-through-dex.md#4-configure-the-rancher-connector) shows how to list a user's group principals. |
| `secret-store`, `secret-store-write` | The `ClusterSecretStore` names, for reading and for `PushSecret`. |
| `c-xxxxx`, `client-xxxxxxxxxx` | A Rancher cluster ID and a Rancher-generated OIDC client ID. |
| `10.43.0.44`, `10.43.0.45` | Fixed ClusterIPs in RKE2's default service range, for [NeuVector](../how-to/sign-in-to-neuvector-with-rancher-through-dex.md) and [OpenEverest](../how-to/sign-in-to-openeverest-with-rancher-through-dex.md). |

## Constraints

- The two fixed ClusterIPs must be free in your cluster's service range.
