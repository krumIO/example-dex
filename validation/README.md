# How to run the validation

This guide runs the checks behind each scenario's Validation section on a workstation, without a cluster. [`validate.sh`](validate.sh) renders every chart with the scenario's values, builds the kustomizations, packs the Fleet bundles, and runs the pinned Dex image in podman with each scenario's configuration, including complete logins against a local stand-in for Rancher. The [reference](../docs/reference.md#validation-checks) lists what each check proves, and the [README](../README.md#validation) explains the stand-in and what the checks leave out.

The following diagram shows the containers the script runs for one scenario.

```mermaid
flowchart LR
    accTitle: Containers in a validation run
    accDescr: The script renders a scenario's values with helm, rewrites host names to local addresses, and runs that configuration as the Dex under test on port 5556. A second Dex on port 5560 stands in for Rancher's provider. e2e_login.py plays the browser and the app, signs in through the Dex under test and checks the ID token.
    values["Scenario values"] -- "helm template,<br/>host names to 127.0.0.1" --> dut["Dex under test<br/>127.0.0.1:5556<br/>UID 1001, read-only root"]
    driver["e2e_login.py<br/>(browser and app)"] -- "authorization code flow" --> dut
    dut -- "PKCE S256, client secret" --> fake["Stand-in for Rancher<br/>Dex on 127.0.0.1:5560/oidc<br/>PKCE enforced"]
    driver -- "password form" --> fake
```

*Figure 1. One validation run: the Dex under test between the test driver and the stand-in for Rancher.*

Contents: [Prerequisites](#prerequisites) · [Running the checks](#running-the-checks) · [Sources](#sources)

## Prerequisites

- `helm` 3.8 or later, `kustomize` 5, `curl`, `openssl`, and `python3` with PyYAML.
- `podman`, able to run containers with host networking. The containers listen on `127.0.0.1` ports 5556 to 5561.
- Network access to `charts.dexidp.io`, `openeverest.io`, `epinio.github.io`, `registry.suse.com`, `ghcr.io` and `accounts.google.com`.
- Optional: the `fleet` CLI from [Fleet's releases](https://github.com/rancher/fleet/releases), and a kubectl context in `KUBE_CONTEXT` for client-side dry runs of the plain manifests. The dry runs only read the cluster's API discovery.

## Running the checks

1. From the repository root, run every check:

   ```sh
   validation/validate.sh
   ```

   The run takes about two minutes. Each check prints `PASS` or `FAIL` with what it proved, and the script stops at the first failure.

2. To run one part only, pass `render` (helm template, kustomize build and fleet apply) or `dex` (the podman runs):

   ```sh
   validation/validate.sh render
   validation/validate.sh dex
   ```

3. To add the client-side dry runs, name a kubectl context whose cluster serves the CRDs the manifests use (Rancher's management cluster does):

   ```sh
   KUBE_CONTEXT=my-rancher validation/validate.sh render
   ```

The script creates its containers and files in a temporary directory and removes them on exit. Every secret the containers see is a random value generated for the run; the one fixed value is the password of the stand-in's test user, `password`, from Dex's own examples.

## Sources

- Fleet releases (CLI): https://github.com/rancher/fleet/releases
- Dex configuration reference (`config.yaml.dist`), v2.46.1: https://github.com/dexidp/dex/blob/v2.46.1/config.yaml.dist
- Dex feature flags, v2.46.1: https://github.com/dexidp/dex/blob/v2.46.1/pkg/featureflags/set.go
