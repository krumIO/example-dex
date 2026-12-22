<!--
owner: Krumware platform engineering
version: 0.1.0
last_updated: 2026-12-22
docs_standard: STD-010
docs_standard_version: 0.0.1
-->

# Pinned versions

The charts, images and APIs this repository was written for, current on 2026-12-22. To test them, see [How to run the validation](../how-to/run-the-validation.md).

## Versions

| Component | Version | Notes | Source |
| --- | --- | --- | --- |
| Dex Helm chart | `dex` 0.26.0 from `https://charts.dexidp.io` | appVersion 2.46.0, released 2026-10-08. The values override the image tag. | [chart index](https://charts.dexidp.io/index.yaml) |
| Dex image | `ghcr.io/dexidp/dex:v2.46.1-distroless@sha256:db30f7d5bcc837e8b903209a3783c751f38f480309833ec906010918ff6c4002` | v2.46.1, released 2026-10-21, is v2.46.0 plus a CA bundle fix. User `dex`, UID and GID 1001. | [release](https://github.com/dexidp/dex/releases/tag/v2.46.1) |
| Epinio Helm chart | `epinio` 1.14.5 from `https://epinio.github.io/helm-charts` | Deploys `ghcr.io/epinio/dex:v2.45.1-epinio-pkce`, upstream Dex code: its binary reports `vcs.revision` `c6793dd2` of epinio/dex, whose tree is identical to dexidp/dex `master` at `a4136db3` (2026-03-09), an ancestor of v2.46.0. It includes the `oidc` connector's PKCE support from v2.45.0 ([dexidp/dex#3777](https://github.com/dexidp/dex/pull/3777)). | [chart repository](https://github.com/epinio/helm-charts), [build commit](https://github.com/epinio/dex/commit/c6793dd26f274f220504719a456f2372fce2c5dc) |
| NeuVector chart (Rancher) | `neuvector` and `neuvector-crd` 110.0.5+up2.12.0 for Rancher 2.15; 111.0.0+up2.12.0 for Rancher 2.16 | NeuVector 5.7.0. OCI: `oci://registry.suse.com/rancher/catalog/neuvector`. | [charts.rancher.io index](https://charts.rancher.io/index.yaml) |
| OpenEverest Helm chart | `openeverest` 1.18.0 from `https://openeverest.io/helm-charts/` | OpenEverest 1.18.0. | [chart index](https://openeverest.io/helm-charts/index.yaml) |
| Fleet | v0.16 (Rancher 2.15), v0.17 (Rancher 2.16) | The bundles were packed with the v0.16.5 CLI and deployed by Fleet v0.16.3. | [releases](https://github.com/rancher/fleet/releases), [`fleet.yaml` reference](https://fleet.rancher.io/reference/ref-fleet-yaml) |
| External Secrets API | `external-secrets.io/v1` (`ExternalSecret`), `v1alpha1` (`PushSecret`) | The API versions served by External Secrets 1.x. | [API reference](https://external-secrets.io/latest/api/externalsecret/) |

## Constraints

- NeuVector's chart version follows the Rancher minor version.
- `validation/validate.sh` repeats the chart and image versions; change both together.
