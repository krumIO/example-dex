<!--
owner: Krumware platform engineering
version: 0.1.0
last_updated: 2026-12-22
docs_standard: STD-010
docs_standard_version: 0.0.1
-->

# How to deploy Dex with Fleet

This guide delivers Dex to one or many downstream clusters with Fleet, Rancher's GitOps engine, and moves Rancher's client secret from Rancher to Dex through External Secrets, so that no secret is ever in Git. Dex is configured exactly as in [the Rancher Apps guide](deploy-dex-from-rancher-apps.md): [`dex/values.yaml`](../../manifests/fleet/dex/values.yaml) is the same file. [The Rancher upstream guide](authenticate-apps-with-rancher-through-dex.md) explains the values.

Three bundles do the work:

| Bundle | Target cluster | Contents |
| --- | --- | --- |
| [`rancher/`](../../manifests/fleet/rancher) | Rancher's management cluster | Dex's `OIDCClient`, and a [`PushSecret`](https://external-secrets.io/latest/api/pushsecret/) that copies the secret Rancher generates into your secret store |
| [`secrets/`](../../manifests/fleet/secrets) | Each downstream cluster | An [`ExternalSecret`](https://external-secrets.io/latest/api/externalsecret/) that builds the Secret `dex-rancher-oidc` from the secret store |
| [`dex/`](../../manifests/fleet/dex) | Each downstream cluster | The Dex chart 0.26.0 with the values |

The following diagram shows how Rancher's client secret reaches Dex without passing through Git or a terminal.

```mermaid
flowchart LR
    accTitle: Rancher's client secret from Rancher to Dex
    accDescr: Rancher generates the OIDC client and its secret in cattle-oidc-client-secrets. A PushSecret writes the secret to the secret store. On each downstream cluster an ExternalSecret reads it into the Secret dex-rancher-oidc, which Dex reads as environment variables.
    subgraph mgmt["Rancher's management cluster (bundle rancher/)"]
        oc["OIDCClient dex"] --> rs["Secret in cattle-oidc-client-secrets,<br/>named after the client ID"]
        rs --> ps["PushSecret"]
    end
    ps --> store[("Secret store item dex-rancher-oidc<br/>clientID, clientSecret")]
    subgraph ds["Each downstream cluster"]
        es["ExternalSecret (bundle secrets/)"] --> s["Secret dex-rancher-oidc"]
        s --> dex["Dex (bundle dex/)<br/>envFrom"]
    end
    store --> es
```

*Figure 1. Git holds the requests (`OIDCClient`, `PushSecret`, `ExternalSecret`); the secret store holds the secret.*

Contents: [Prerequisites](#prerequisites) · [1. Copy the bundles into your Fleet repository](#1-copy-the-bundles-into-your-fleet-repository) · [2. Deliver the management-cluster bundle](#2-deliver-the-management-cluster-bundle) · [3. Deliver the downstream bundles](#3-deliver-the-downstream-bundles) · [4. Set the order between bundles](#4-set-the-order-between-bundles) · [5. Verify the deployment](#5-verify-the-deployment) · [Secret rotation](#secret-rotation) · [Rollback](#rollback) · [Troubleshooting](#troubleshooting) · [Sources](#sources) · [Validation](#validation)

## Prerequisites

- Rancher 2.14 or later with the `oidc-provider` feature flag active, and Fleet (Rancher's **Continuous Delivery**).
- A Git repository that Fleet can read.
- The [External Secrets Operator](https://external-secrets.io) on Rancher's management cluster and on each downstream cluster, with a `ClusterSecretStore` that can write on the management cluster (`secret-store-write` here) and one that can read on the downstream clusters (`secret-store`). Both point at the same backend, such as Vault, AWS Secrets Manager or 1Password.
- On each downstream cluster: an ingress controller, a DNS name for Dex, and the TLS Secret `dex-tls` (see [the Rancher Apps guide](deploy-dex-from-rancher-apps.md#prerequisites)).

Run every command from the root of this repository.

## 1. Copy the bundles into your Fleet repository

Copy the three folders into your Fleet repository, for example under `dex/`:

```sh
mkdir -p <fleet-repo>/dex
cp -r manifests/fleet/{rancher,secrets,dex} <fleet-repo>/dex/
```

Edit the copies:

- [`rancher/oidcclient.yaml`](../../manifests/fleet/rancher/oidcclient.yaml) and [`dex/values.yaml`](../../manifests/fleet/dex/values.yaml): replace `dex.example.com` and `rancher.example.com`.
- [`rancher/pushsecret.yaml`](../../manifests/fleet/rancher/pushsecret.yaml) and [`secrets/externalsecret.yaml`](../../manifests/fleet/secrets/externalsecret.yaml): replace `secret-store-write`, `secret-store` and the item name `dex-rancher-oidc` with yours.
- [`secrets/fleet.yaml`](../../manifests/fleet/secrets/fleet.yaml): set `dependsOn` to the labels of the bundle that installs External Secrets and your `ClusterSecretStore`.

Each folder is one bundle because each has its own `fleet.yaml`. The `secrets/` bundle is plain manifests on purpose. Fleet applies loose manifests only in a bundle without a Helm chart, and applies them as written, without Helm templating, unless they sit in a `templates/` folder ([`render/helm.go`](https://github.com/rancher/fleet/blob/v0.16.5/internal/helmdeployer/render/helm.go)). That keeps the `{{ }}` of an `ExternalSecret` template intact, which [the NeuVector guide](sign-in-to-neuvector-with-rancher-through-dex.md) relies on for `neuvector-secret`.

## 2. Deliver the management-cluster bundle

The `rancher/` bundle runs in the `fleet-local` workspace, which targets Rancher's management cluster. Deliver it in two passes, the `OIDCClient` first and the `PushSecret` second, because the `PushSecret` must name the Secret Rancher creates, and Rancher names that Secret after the client ID it generates.

1. Create the `dex-oidc-client` GitRepo from [`gitrepos.yaml`](../../manifests/fleet/gitrepos.yaml) with `rancher/pushsecret.yaml` moved out of the folder, or apply the `OIDCClient` by hand:

   ```sh
   kubectl --context rancher-local apply -f manifests/fleet/rancher/oidcclient.yaml
   kubectl --context rancher-local get oidcclient dex -o jsonpath='{.status.clientID}{"\n"}'
   ```

2. Put that client ID in `selector.secret.name` of `rancher/pushsecret.yaml`, commit, and let Fleet apply the bundle. The `PushSecret` writes `client-secret-1` to the item `dex-rancher-oidc`, property `clientSecret`.
3. Add the client ID to the same item as the property `clientID`, by hand. It is not a secret, and no Kubernetes Secret carries it for `PushSecret` to copy.

Two settings protect the client ID from a bundle reinstall, which happens when a bundle is renamed or moved: `helm.sh/resource-policy: keep` on the `OIDCClient` stops Helm from deleting it, and `helm.takeOwnership: true` in [`rancher/fleet.yaml`](../../manifests/fleet/rancher/fleet.yaml) lets the next install adopt the kept object. A deleted and recreated `OIDCClient` gets a new client ID, and every Dex using the old one stops working.

## 3. Deliver the downstream bundles

Create the `dex` [GitRepo](https://fleet.rancher.io/ref-gitrepo) from [`gitrepos.yaml`](../../manifests/fleet/gitrepos.yaml) in the `fleet-default` workspace, with your repository URL and a cluster selector, then label the clusters that should run Dex:

```sh
kubectl --context rancher-local apply -f manifests/fleet/gitrepos.yaml
kubectl --context rancher-local -n fleet-default label clusters.fleet.cattle.io <cluster> dex=true
```

[`dex/fleet.yaml`](../../manifests/fleet/dex/fleet.yaml) ([reference](https://fleet.rancher.io/reference/ref-fleet-yaml)) pins the chart (`https://charts.dexidp.io`, `dex` 0.26.0) and sets `namespaceLabels`, so Fleet creates the `dex` namespace with the Pod Security labels before it installs the chart, and the admission controller enforces `restricted` on Dex's first pod. Bundle names are unique within a workspace; rename `dex` and `dex-secrets` if another GitRepo in the workspace uses those names.

## 4. Set the order between bundles

`dependsOn` makes Fleet wait until the bundles it names are ready before it deploys a bundle. This scenario uses it once:

- `secrets/` depends on the bundle that installs External Secrets and its `ClusterSecretStore`. Without it, the first deployment can fail with `no matches for kind "ExternalSecret"` until the CRD arrives; with it, Fleet waits instead.

`dex/` does not depend on `secrets/`. Dex's `envFrom` is not optional, so its pod waits in `CreateContainerConfigError` until `dex-rancher-oidc` exists and then starts without help. A `dependsOn` there would also work, at the cost of holding the whole release back; the commented block in [`dex/fleet.yaml`](../../manifests/fleet/dex/fleet.yaml) shows it.

## 5. Verify the deployment

```sh
kubectl --context rancher-local -n fleet-default get bundles -l fleet.cattle.io/repo-name=dex
kubectl --context downstream -n dex get externalsecret dex-rancher-oidc
kubectl --context downstream -n dex rollout status deploy/dex
curl -s https://dex.example.com/.well-known/openid-configuration | jq -r .issuer
```

Expected: both bundles `Ready`, the `ExternalSecret` `SecretSynced`, the rollout complete, and the issuer `https://dex.example.com`. Then run the PKCE and login checks from [the Rancher upstream guide](authenticate-apps-with-rancher-through-dex.md#8-verify-the-login).

A bundle reports `Ready` when its resources are ready, so a Dex that cannot reach Rancher (log line `failed to open all connectors (1/1)`) keeps the `dex` bundle `NotReady`.

## Secret rotation

To rotate Rancher's client secret, [annotate](https://documentation.suse.com/cloudnative/rancher-manager/v2.16/en/rancher-admin/users/authn-and-authz/configure-oidc-provider.html) the `OIDCClient` on Rancher's management cluster. Rancher replaces the value under the same key, `client-secret-1`, and removes the annotation:

```sh
kubectl --context rancher-local annotate oidcclient dex cattle.io/oidc-client-secret-regenerate=client-secret-1
```

The `PushSecret` copies the new value on its next refresh (`refreshInterval: 1h`), and each `ExternalSecret` on its next one. Dex reads its environment only at start, so restart it afterward:

```sh
kubectl --context downstream -n dex rollout restart deploy/dex
```

## Rollback

1. Delete the `dex` GitRepo. Fleet uninstalls the `dex` and `dex-secrets` bundles from every cluster.
2. If you no longer need the client, delete the `dex-oidc-client` GitRepo too. The kept `OIDCClient` remains on Rancher's management cluster; delete it with `kubectl --context rancher-local delete oidcclient dex`.

## Troubleshooting

Errors that Dex or Rancher's provider reports in any guide are listed under Known errors in the [Dex](../reference/dex.md#known-errors) and [Rancher OIDC provider](../reference/rancher-oidc-provider.md#known-errors) references.

## Sources

- Fleet `fleet.yaml` reference: https://fleet.rancher.io/reference/ref-fleet-yaml
- Fleet GitRepo resource: https://fleet.rancher.io/ref-gitrepo
- Fleet raw manifests and Helm charts in one bundle, v0.16.5: https://github.com/rancher/fleet/blob/v0.16.5/internal/helmdeployer/render/helm.go
- External Secrets `ExternalSecret`: https://external-secrets.io/latest/api/externalsecret/
- External Secrets `PushSecret`: https://external-secrets.io/latest/api/pushsecret/
- Rancher OIDC provider, client secret annotations: https://documentation.suse.com/cloudnative/rancher-manager/v2.16/en/rancher-admin/users/authn-and-authz/configure-oidc-provider.html

For every setting, see the [Dex reference](../reference/dex.md) and the [Rancher OIDC provider reference](../reference/rancher-oidc-provider.md).

## Validation

Run on 2026-12-22:

- Offline, with [`validation/validate.sh`](../../validation/validate.sh):
  - `fleet apply -o -` (Fleet CLI v0.16.5) packs each of the three bundles.
  - `helm template` renders [`dex/values.yaml`](../../manifests/fleet/dex/values.yaml), which is byte-identical to [the Rancher Apps guide's](deploy-dex-from-rancher-apps.md).
  - The pinned image runs it in podman and completes a login against a local stand-in for Rancher.
- A GitRepo on Rancher 2.15.3 (Fleet v0.16.3) pointed at this folder's `dex/` bundle on a feature branch of this repository, targeted at one Harvester (RKE2) cluster, with `targetNamespace` set to a sandbox namespace labeled `restricted`:
  - Fleet created the bundle, and Helm installed chart 0.26.0.
  - The admission controller admitted Dex's pod, and the pod read the hand-made `dex-rancher-oidc` Secret.
  - Dex then exited with `failed to open all connectors (1/1)`, because `rancher.example.com` does not resolve, and the bundle stayed `NotReady`, as described under [Verification](#5-verify-the-deployment).
  - Deleting the GitRepo removed the bundle and the Helm release.

Not run: the `secrets/` and `rancher/` bundles against a real secret store, and the rotation.
