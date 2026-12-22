---
owner: Krumware platform engineering
version: 0.1.0
last_updated: 2026-12-22
---

# How to run the validation

This guide runs the checks behind each scenario's Validation section on a workstation, without a cluster: it renders every chart with the scenario's values, builds the kustomizations, packs the Fleet bundles, and runs the pinned Dex image in podman with each scenario's configuration, including complete logins.

Contents: [Prerequisites](#prerequisites) · [Running the checks](#running-the-checks) · [What the checks cover](#what-the-checks-cover) · [The stand-in for Rancher](#the-stand-in-for-rancher) · [Limits](#limits) · [Sources](#sources)

## Prerequisites

- `helm` 3.8 or later, `kustomize` 5, `curl`, `openssl`, and `python3` with PyYAML.
- `podman`, able to run containers with host networking. The containers listen on `127.0.0.1` ports 5556 to 5561.
- Network access to `charts.dexidp.io`, `openeverest.io`, `epinio.github.io`, `registry.suse.com`, `ghcr.io` and `accounts.google.com`.
- Optional: the `fleet` CLI from [Fleet's releases](https://github.com/rancher/fleet/releases), and a kubectl context in `KUBE_CONTEXT` for client-side dry runs of the plain manifests.

## Running the checks

From the repository root:

```sh
validation/validate.sh            # every check, about two minutes
validation/validate.sh render     # only helm template, kustomize build and fleet apply
validation/validate.sh dex        # only the podman runs
KUBE_CONTEXT=my-cluster validation/validate.sh render
```

Each check prints `PASS` or `FAIL` with what it proved, and the script stops at the first failure. It creates its containers and files in a temporary directory and removes them on exit. The secrets the containers see are random values generated for the run.

## What the checks cover

| Check | Proves |
| --- | --- |
| `helm template` with each Dex values file | The values render with chart 0.26.0; the image is pinned by digest; the pod has the `restricted` security settings (`runAsNonRoot`, `RuntimeDefault` seccomp, no privilege escalation, all capabilities dropped, allowed volume types). |
| `helm template` of NeuVector, OpenEverest and Epinio | Those values render with the pinned chart versions, and produce the settings the scenarios rely on (`everest-settings`, `everest-rbac`, Epinio's `dex-config` connector). |
| `kustomize build` over chart output | The `hostAliases` post-renders of scenarios 04 and 05 apply to the right Deployments, arranged the way Fleet arranges them (`fleet-manifests.yaml` first in `resources`). |
| `fleet apply -o -` | Each `fleet.yaml` parses and packs into a bundle. |
| `dex serve` in podman | Each configuration, as the chart renders it, starts under the pod's restrictions (UID 1001, read-only root filesystem with `/tmp` writable, no capabilities), with connector failures and unknown configuration keys made fatal. The discovery document names the expected issuer and endpoints. |
| Logins with [`e2e_login.py`](e2e_login.py) | A full authorization code flow through each scenario's Dex and its clients: confidential without PKCE, public with PKCE, Dex sending S256 upstream, groups in the ID token, the Epinio chain through two Dex instances. |
| CORS requests | Dex answers the listed browser origins only, including a token endpoint preflight. |

To run a scenario's configuration in podman, the script changes three things and nothing else: the issuer and callback host names become `127.0.0.1` addresses, Rancher's issuer becomes the stand-in, and `kubernetes` storage becomes `memory`.

## The stand-in for Rancher

Rancher cannot run on a workstation, so [`fake-rancher.yaml`](fake-rancher.yaml) configures a second Dex at `http://127.0.0.1:5560/oidc` to behave like Rancher's provider in the ways the scenarios depend on:

- It refuses an authorization request without an S256 challenge (`oauth2.pkce.enforce` with only `S256` allowed).
- It requires the client secret at its token endpoint for Dex's client.
- It returns groups in Rancher's principal format, such as `github_team://TEAM_ID`, and only when the `groups` scope is requested.

It differs from Rancher elsewhere: its endpoints are `/oidc/auth` and `/oidc/token` instead of `/oidc/authorize` and `/oidc/token`, its error text is Dex's (`PKCE is required`), it does not model `OIDCClient.spec.scopes`, and it issues an `email` claim when asked, which Rancher never does. The user is Dex's example user with the password `password`.

## Limits

These checks do not replace a cluster: they do not exercise ingress, certificates, DNS, Pod Security admission itself, Rancher's real provider, NeuVector, OpenEverest or Epinio's servers, or Google. Each scenario's Validation section says which of those were exercised elsewhere.

## Sources

- Dex configuration reference (`config.yaml.dist`), v2.46.1: https://github.com/dexidp/dex/blob/v2.46.1/config.yaml.dist
- Dex feature flags, v2.46.1: https://github.com/dexidp/dex/blob/v2.46.1/pkg/featureflags/set.go
- Fleet kustomize post-render, v0.16.5: https://github.com/rancher/fleet/blob/v0.16.5/internal/helmdeployer/kustomize/kustomize.go
- Kubernetes Pod Security Standards: https://kubernetes.io/docs/concepts/security/pod-security-standards/
