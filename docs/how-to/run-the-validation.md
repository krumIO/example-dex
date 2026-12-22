<!--
owner: Krumware platform engineering
version: 0.1.0
last_updated: 2026-12-22
docs_standard: STD-010
docs_standard_version: 0.0.1
-->

# How to run the validation

This guide runs every check in this repository on a workstation, without a cluster, and ends with each one reported as `PASS`. The checks render the charts, build the kustomizations, pack the Fleet bundles, and sign in through the pinned Dex image in podman. [Offline validation without a cluster](../explanation/offline-validation-without-a-cluster.md) explains the stand-in for Rancher they use.

The following diagram shows the containers the script runs for one configuration.

```mermaid
flowchart LR
    accTitle: Containers in a validation run
    accDescr: The script renders a folder's values with helm, rewrites host names to local addresses, and runs that configuration as the Dex under test on port 5556. A second Dex on port 5560 stands in for Rancher's provider. e2e_login.py plays the browser and the app, signs in through the Dex under test and checks the ID token.
    values["Values from manifests/"] -- "helm template,<br/>host names to 127.0.0.1" --> dut["Dex under test<br/>127.0.0.1:5556<br/>UID 1001, read-only root"]
    driver["e2e_login.py<br/>(browser and app)"] -- "authorization code flow" --> dut
    dut -- "PKCE S256, client secret" --> fake["Stand-in for Rancher<br/>Dex on 127.0.0.1:5560/oidc<br/>PKCE enforced"]
    driver -- "password form" --> fake
```

*Figure 1. One validation run: the Dex under test between the test driver and the stand-in for Rancher.*

## Prerequisites

- `helm` 3.8 or later, `kustomize` 5, `curl`, `openssl`, and `python3` with PyYAML.
- `podman`, able to run containers with host networking. The containers listen on `127.0.0.1` ports 5556 to 5561.
- Network access to `charts.dexidp.io`, `openeverest.io`, `epinio.github.io`, `registry.suse.com`, `ghcr.io` and `accounts.google.com`.
- Optional: the `fleet` CLI from [Fleet's releases](https://github.com/rancher/fleet/releases), and a kubectl context in `KUBE_CONTEXT` for client-side dry runs of the plain manifests. The dry runs only read the cluster's API discovery.

Run every command from the root of this repository.

## 1. Run the checks

```sh
validation/validate.sh
```

The run takes about two minutes. The script creates its containers and files in a temporary directory and removes them on exit. Every secret the containers see is a random value generated for the run; the one fixed value is the password of the stand-in's test user, `password`, from [Dex's own examples](https://github.com/dexidp/dex/blob/v2.46.1/config.yaml.dist).

## 2. Verify the result

Each check prints `PASS` or `FAIL` with what it proved, and the script stops at the first failure. A complete run ends with:

```text
All checks passed.
```

A `SKIP` line means the optional `fleet` CLI is not installed.

## One part only

Pass `render` (helm template, kustomize build and fleet apply) or `dex` (the podman runs):

```sh
validation/validate.sh render
validation/validate.sh dex
```

## Client-side dry runs

Name a kubectl context whose cluster serves the CRDs the manifests use. Rancher's management cluster does:

```sh
KUBE_CONTEXT=my-rancher validation/validate.sh render
```

## Sources

- Fleet releases (CLI): https://github.com/rancher/fleet/releases
- Dex configuration reference (`config.yaml.dist`), v2.46.1: https://github.com/dexidp/dex/blob/v2.46.1/config.yaml.dist

For every check and what it proves, see the [validate.sh reference](../reference/validate-sh.md).

## Validation

Run on 2026-12-22: `validate.sh render`, with the Fleet CLI v0.16.5 and `KUBE_CONTEXT` set, and `validate.sh dex`, side by side on one Linux (WSL 2) machine. All checks passed in both.
