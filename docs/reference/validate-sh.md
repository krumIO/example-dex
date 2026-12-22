<!--
owner: Krumware platform engineering
version: 0.1.0
last_updated: 2026-12-22
docs_standard: STD-010
docs_standard_version: 0.0.1
-->

# validate.sh

`validation/validate.sh` checks every folder in `manifests/` without a cluster. For what it cannot check, see [Offline validation without a cluster](../explanation/offline-validation-without-a-cluster.md); to run it, see [How to run the validation](../how-to/run-the-validation.md).

## Files

| Path | Content |
| --- | --- |
| [`validation/validate.sh`](../../validation/validate.sh) | The checks |
| [`validation/e2e_login.py`](../../validation/e2e_login.py) | Plays the browser and the app in a login |
| [`validation/fake-rancher.yaml`](../../validation/fake-rancher.yaml) | The stand-in for Rancher's provider |
| [`validation/yamltool.py`](../../validation/yamltool.py) | Reads and rewrites the rendered YAML |

## Commands

| Command | Shows |
| --- | --- |
| `validation/validate.sh` | Every check |
| `validation/validate.sh render` | `helm template`, `kustomize build` and `fleet apply` only |
| `validation/validate.sh dex` | The podman runs and logins only |

## Checks

| Check | Evidence |
| --- | --- |
| `helm template` with each Dex values file | The values render with chart 0.26.0; the image is pinned by digest; the pod has the `restricted` security settings (`runAsNonRoot`, `RuntimeDefault` seccomp, no privilege escalation, all capabilities dropped, allowed volume types). |
| `helm template` with `private-ca-values.yaml` added | The Rancher Apps values still render with the `restricted` settings, and the pod mounts both `/tmp` and the CA. |
| `helm template` of NeuVector, OpenEverest and Epinio | Those values render with the pinned chart versions and produce the settings the guides rely on (`everest-settings`, `everest-rbac`, Epinio's `dex-config` connector). |
| `kustomize build` over chart output | The `hostAliases` post-renders of [NeuVector](../how-to/sign-in-to-neuvector-with-rancher-through-dex.md) and [OpenEverest](../how-to/sign-in-to-openeverest-with-rancher-through-dex.md) apply to the right Deployments, arranged the way [Fleet arranges them](https://github.com/rancher/fleet/tree/v0.16.5/internal/helmdeployer) (`fleet-manifests.yaml` first in `resources`). |
| `fleet apply -o -` | Each `fleet.yaml` parses and packs into a bundle. |
| `kubectl apply --dry-run=client` | Each plain manifest is valid for the API versions a cluster serves (only with `KUBE_CONTEXT`). |
| `dex serve` in podman | Each configuration, as the chart renders it, starts under the pod's restrictions (UID 1001, read-only root filesystem with `/tmp` writable, no capabilities), with connector failures and unknown configuration keys made fatal. The discovery document names the expected issuer and endpoints. |
| Logins with [`e2e_login.py`](../../validation/e2e_login.py) | A full authorization code flow through each folder's Dex and its clients: confidential without PKCE, public with PKCE, Dex sending S256 upstream, groups in the ID token, and the Epinio chain through two Dex instances. |
| CORS requests | Dex answers the listed browser origins only, including a token endpoint preflight. |

## Constraints

- In podman the script changes three things: the issuer and callback host names become `127.0.0.1` addresses, Rancher's issuer becomes the stand-in, and `kubernetes` storage becomes `memory`.
- `kubectl apply --dry-run=client` runs only when `KUBE_CONTEXT` is set, and `fleet apply` only when the `fleet` CLI is installed.
- The containers use host networking and ports 5556 to 5561 on `127.0.0.1`.
