<!--
owner: Krumware platform engineering
version: 0.1.0
last_updated: 2026-12-22
docs_standard: STD-010
docs_standard_version: 0.0.1
-->

# How to sign in to NeuVector with Rancher through Dex

This guide turns on NeuVector's **Login with OpenID** with Rancher identities, through a Dex of NeuVector's own, and maps Rancher groups to NeuVector roles. Rancher's single sign-on link to NeuVector keeps working next to it.

NeuVector offers two ways to sign in with a Rancher account, and they work differently:

- **Rancher single sign-on.** Rancher's cluster menu links to NeuVector through Rancher's proxy, and NeuVector trusts the Rancher session. The chart enables it with `controller.ranchersso.enabled` and `global.cattle.url`, and no OIDC is involved. Rancher Apps sets both values; Fleet and Helm installs set them in the values ([step 5](#5-install-neuvector)).
- **Login with OpenID.** The console's own URL offers **Login with OpenID**. Pointed straight at Rancher's provider, it fails. NeuVector 5.7.0 sends no PKCE challenge ([`auth.go`](https://github.com/neuvector/neuvector/blob/v5.7.0/share/auth/auth.go)), Rancher [sends the browser back without a code](https://github.com/rancher/rancher/blob/v2.16.0/pkg/oidc/provider/authorize.go), and the controller logs `OpenID Connect code not present`. Dex between them fixes that, because Dex uses PKCE toward Rancher and accepts NeuVector's plain confidential client.

The folders are Fleet bundles, and the same files work with Helm and kubectl:

| Folder | Target cluster | Contents |
| --- | --- | --- |
| [`rancher/`](../../manifests/neuvector/rancher) | Rancher's management cluster | `OIDCClient` `neuvector-dex` |
| [`dex/`](../../manifests/neuvector/dex) | The NeuVector cluster | Dex chart 0.26.0 with [`values.yaml`](../../manifests/neuvector/dex/values.yaml) |
| [`neuvector-crd/`](../../manifests/neuvector/neuvector-crd), [`neuvector/`](../../manifests/neuvector/neuvector) | The NeuVector cluster | Rancher's NeuVector charts, with a kustomize post-render for the controller |
| [`neuvector-config/`](../../manifests/neuvector/neuvector-config) | The NeuVector cluster | The Secret `neuvector-secret` with `oidcinitcfg.yaml`, and a fixed-address Service for the issuer |

The following diagram shows both ways in. Only the Login with OpenID path touches Dex.

```mermaid
flowchart LR
    accTitle: NeuVector's two Rancher login paths
    accDescr: Rancher single sign-on goes from Rancher's UI through Rancher's proxy to NeuVector's manager. Login with OpenID goes from NeuVector's console to Dex, which signs in at Rancher's OIDC provider with PKCE; NeuVector's controller exchanges the code at Dex.
    user((User))
    user -- "Rancher UI, cluster menu" --> rproxy["Rancher proxy<br/>RANCHER_SSO, RANCHER_EP"] --> mgr["NeuVector manager"]
    user -- "neuvector.example.com,<br/>Login with OpenID" --> mgr
    mgr -.->|redirect| dex["Dex<br/>neuvector-dex.example.com"]
    dex -- "PKCE S256, client secret" --> roidc["Rancher /oidc"]
    ctrl["NeuVector controller"] -- "code exchange, keys<br/>(no PKCE)" --> dex
    mgr --- ctrl
```

*Figure 1. Rancher single sign-on and Login with OpenID, side by side.*

Contents: [Prerequisites](#prerequisites) · [1. Register Dex in Rancher](#1-register-dex-in-rancher) · [2. Create the Secrets](#2-create-the-secrets) · [3. Install Dex](#3-install-dex) · [4. Make the issuer reachable from the controller](#4-make-the-issuer-reachable-from-the-controller) · [5. Install NeuVector](#5-install-neuvector) · [6. Map groups to roles](#6-map-groups-to-roles) · [7. Verify both logins](#7-verify-both-logins) · [Rollback](#rollback) · [Troubleshooting](#troubleshooting) · [Sources](#sources) · [Validation](#validation)

## Prerequisites

- Rancher 2.15 or 2.16 with the `oidc-provider` feature flag active. The NeuVector chart from Rancher is `110.0.5+up2.12.0` for Rancher 2.15 and `111.0.0+up2.12.0` for Rancher 2.16; both ship NeuVector 5.7.0. Use the one for your Rancher in [`neuvector/fleet.yaml`](../../manifests/neuvector/neuvector/fleet.yaml) and [`neuvector-crd/fleet.yaml`](../../manifests/neuvector/neuvector-crd/fleet.yaml).
- Host names for NeuVector's console (`neuvector.example.com`) and its Dex (`neuvector-dex.example.com`), with certificates from a CA that both browsers and the NeuVector controller image trust, such as Let's Encrypt. A private CA was not tested.
- An ingress controller. The examples use RKE2's bundled Traefik.
- External Secrets, if you use the `ExternalSecret` in [`neuvector-config/`](../../manifests/neuvector/neuvector-config); otherwise the kubectl commands below.

To stay inside Rancher's support statement, install NeuVector from Rancher Apps and add Dex with Fleet or Helm. [Rancher's documentation](https://documentation.suse.com/cloudnative/rancher-manager/v2.15/en/integrations/neuvector/overview.html) lists "Fleet multi-cluster deployment is not supported" for its NeuVector chart; the bundles here deliver it to one cluster each and work, but outside that statement.

Run every command from the root of this repository.

## 1. Register Dex in Rancher

Register Dex with Rancher's provider. [`rancher/oidcclient.yaml`](../../manifests/neuvector/rancher/oidcclient.yaml) names Dex's callback, not NeuVector's, and allows the `groups` scope that NeuVector's role mapping needs:

```sh
kubectl --context rancher-local apply -f manifests/neuvector/rancher/oidcclient.yaml
```

With Fleet, deliver the folder through a GitRepo in the `fleet-local` workspace, as in [the Fleet guide](deploy-dex-with-fleet.md#2-deliver-the-management-cluster-bundle). The `keep` annotation and `helm.takeOwnership` keep the client ID stable if the bundle is ever reinstalled.

## 2. Create the Secrets

Dex needs three values in the Secret `neuvector-dex-secrets`: Rancher's client ID and secret, and the secret of NeuVector's static client, which you generate. NeuVector needs that same client secret inside its `oidcinitcfg.yaml`.

```sh
kubectl --context downstream create namespace neuvector-dex
kubectl --context downstream label namespace neuvector-dex \
  pod-security.kubernetes.io/enforce=restricted pod-security.kubernetes.io/warn=restricted

CLIENT_ID=$(kubectl --context rancher-local get oidcclient neuvector-dex -o jsonpath='{.status.clientID}')
kubectl --context downstream -n neuvector-dex create secret generic neuvector-dex-secrets \
  --from-literal=RANCHER_OIDC_CLIENT_ID="$CLIENT_ID" \
  --from-file=RANCHER_OIDC_CLIENT_SECRET=<(kubectl --context rancher-local -n cattle-oidc-client-secrets \
      get secret "$CLIENT_ID" -o jsonpath='{.data.client-secret-1}' | base64 -d) \
  --from-file=NEUVECTOR_CLIENT_SECRET=<(openssl rand -hex 32)
```

The admin account gets its first password from the Secret `neuvector-bootstrap-secret`; the chart's `bootstrapPassword` stays empty so the password is never in Git. Use at least 8 characters with upper case, lower case and a digit:

```sh
kubectl --context downstream create namespace cattle-neuvector-system
kubectl --context downstream -n cattle-neuvector-system create secret generic neuvector-bootstrap-secret \
  --from-file=bootstrapPassword=<(printf '%s' "$(openssl rand -base64 18)Aa1")
```

Keep that account as the break-glass login, and store the password you set at the first login in your password manager.

## 3. Install Dex

[`dex/values.yaml`](../../manifests/neuvector/dex/values.yaml) is [the Rancher Apps guide's](deploy-dex-from-rancher-apps.md) configuration with NeuVector's host names and one static client:

```yaml
staticClients:
  - id: neuvector
    name: NeuVector
    secretEnv: NEUVECTOR_CLIENT_SECRET
    redirectURIs:
      - https://neuvector.example.com/openId_auth
```

`/openId_auth` is the console's [OpenID callback](https://github.com/neuvector/manager/blob/main/admin/src/main/scala/com/neu/api/authentication/OpenIdAuthApi.scala). The client is confidential: NeuVector's controller exchanges the code server-side with the secret, and without PKCE, which Dex accepts. Dex keeps `memory` storage and one replica: NeuVector takes the ID token once and keeps its own session, so a Dex restart only interrupts logins in progress.

```sh
helm upgrade --install neuvector-dex dex --repo https://charts.dexidp.io --version 0.26.0 \
  --kube-context downstream -n neuvector-dex -f manifests/neuvector/dex/values.yaml
```

With Fleet, the [`dex/`](../../manifests/neuvector/dex) bundle does the same.

## 4. Make the issuer reachable from the controller

NeuVector's controller fetches Dex's discovery document, keys and token endpoint at the issuer URL, `https://neuvector-dex.example.com`, and compares the ID token's `iss` with that URL. It must therefore reach Dex at the same URL the browser uses; an internal Service name does not work. Check from inside the cluster:

```sh
kubectl --context downstream run issuer-check --rm -it --restart=Never --image=curlimages/curl:8.11.1 -- \
  curl -s -o /dev/null -w '%{http_code}\n' https://neuvector-dex.example.com/.well-known/openid-configuration
```

`200` means the controller can reach it; skip the rest of this step. A DNS error is common when the name exists only in a private or split-horizon zone that cluster DNS does not serve, such as a tailnet or a laptop's VPN. In that case point the name at the ingress controller for the controller pods only:

1. Create a Service with a fixed ClusterIP in front of the ingress controller's HTTPS port. [`neuvector-config/service-dex-issuer.yaml`](../../manifests/neuvector/neuvector-config/service-dex-issuer.yaml) does that for RKE2's Traefik with `10.43.0.44`, an address in the low band of RKE2's default service range, which [Kubernetes keeps for addresses set by hand](https://kubernetes.io/docs/concepts/services-networking/cluster-ip-allocation/). Check that yours is free with `kubectl get ipaddresses`.
2. Give the controller a [`hostAliases`](https://kubernetes.io/docs/tasks/network/customize-hosts-file-for-pods/) entry for the issuer's name and that address. The chart has no value for it, so [`neuvector/kustomize/kustomization.yaml`](../../manifests/neuvector/neuvector/kustomize/kustomization.yaml) patches the `neuvector-controller-pod` Deployment. Fleet runs it as a post-render because [`neuvector/fleet.yaml`](../../manifests/neuvector/neuvector/fleet.yaml) sets `kustomize.dir`; Fleet writes the chart's output to `fleet-manifests.yaml` and adds it to the kustomization's resources itself ([`kustomize.go`](https://github.com/rancher/fleet/blob/v0.16.5/internal/helmdeployer/kustomize/kustomize.go)).

The controller then meets the same Traefik route and certificate as a browser does. Nothing else in its `/etc/hosts` changes, so Rancher single sign-on, which uses `global.cattle.url`, is unaffected. Only the controller needs the entry; the manager relays the browser's callback to it.

Without Fleet, apply the same patch after each install or upgrade of the chart:

```sh
kubectl --context downstream -n cattle-neuvector-system patch deployment neuvector-controller-pod --type json \
  -p '[{"op":"add","path":"/spec/template/spec/hostAliases","value":[{"ip":"10.43.0.44","hostnames":["neuvector-dex.example.com"]}]}]'
```

## 5. Install NeuVector

[`neuvector/values.yaml`](../../manifests/neuvector/neuvector/values.yaml) carries the settings that matter here:

- `global.cattle.url` and `global.cattle.clusterName`: Rancher Apps fills these in for single sign-on; Fleet and Helm do not, so set them by hand. The cluster name is the cluster's ID in Rancher (`c-xxxxx`).
- `controller.ranchersso.enabled: true`: the chart turns on Rancher's single sign-on link.
- `controller.secret.enabled: false`: the controller reads `oidcinitcfg.yaml` from the Secret `neuvector-secret`, which the chart's projected volume mounts when it exists.
- `ingressController: traefik`: the chart annotates the manager Service so Traefik talks HTTPS to the console, which serves HTTPS itself.

Create `neuvector-secret` before NeuVector starts. With External Secrets, adapt [`neuvector-config/externalsecret-neuvector-secret.yaml`](../../manifests/neuvector/neuvector-config/externalsecret-neuvector-secret.yaml) to your store, and keep it in a bundle of plain manifests, where Fleet applies its `{{ }}` template untouched. Without External Secrets, read the client secret straight from Dex's Secret with kubectl:

```sh
kubectl --context downstream -n cattle-neuvector-system create secret generic neuvector-secret \
  --from-file=oidcinitcfg.yaml=<(cat <<EOF
always_reload: true
Issuer: https://neuvector-dex.example.com
Client_ID: neuvector
Client_Secret: "$(kubectl --context downstream -n neuvector-dex get secret neuvector-dex-secrets -o jsonpath='{.data.NEUVECTOR_CLIENT_SECRET}' | base64 -d)"
Group_Claim: groups
Scopes:
  - openid
  - profile
  - groups
Enable: true
Default_Role: ""
group_mapped_roles:
  - group: "github_team://TEAM_ID"
    global_role: admin
EOF
)
```

`always_reload: true` [re-applies the file](https://open-docs.neuvector.com/deploying/production/configmap) every time the controller starts, so the Secret stays the source of truth.

Leave `neuvector-store-secret` alone. The controller creates it and rotates the keys in it; an `ExternalSecret` that overwrote it would leave the encrypted configuration backups unreadable. Back it up after the first start instead.

Install the charts. With Fleet, the `neuvector-crd/`, `neuvector-config/` and `neuvector/` bundles do it, and `neuvector/` waits for the other two and for Dex through `dependsOn`. Fleet takes the charts straight from Rancher's OCI registry (`helm.repo: oci://registry.suse.com/rancher/catalog/neuvector`), because the [index at `charts.rancher.io`](https://charts.rancher.io/index.yaml) points at OCI tags spelled with `_` in place of `+`, which Fleet rejects as a version mismatch. With Helm:

```sh
helm upgrade --install neuvector-crd oci://registry.suse.com/rancher/catalog/neuvector-crd \
  --version 110.0.5+up2.12.0 --kube-context downstream -n cattle-neuvector-system
helm upgrade --install neuvector oci://registry.suse.com/rancher/catalog/neuvector \
  --version 110.0.5+up2.12.0 --kube-context downstream -n cattle-neuvector-system -f manifests/neuvector/neuvector/values.yaml
```

On Rancher 2.16, use `--version 111.0.0+up2.12.0` for both charts.

NeuVector's enforcer needs privileged pods, so `cattle-neuvector-system` stays at the Pod Security level `privileged`; only Dex's namespace is `restricted`.

## 6. Map groups to roles

Dex passes Rancher's group principals to NeuVector unchanged, so `group_mapped_roles` uses Rancher's strings, such as `github_team://<team ID>`. [The Rancher upstream guide](authenticate-apps-with-rancher-through-dex.md#4-configure-the-rancher-connector) shows how to list a user's principals. Each entry maps a group to a global role (`admin`, `reader`, `ciops`, or a custom role), and `role_domains` can grant a role in some namespaces only:

```yaml
group_mapped_roles:
  - group: "github_team://TEAM_ID"
    global_role: admin
  - group: "github_team://OTHER_TEAM_ID"
    global_role: ""
    role_domains:
      reader:
        - payments
        - checkout
```

`Default_Role: ""` gives users in no mapped group no access at all. Set it to `reader` to give every Rancher user read-only access.

## 7. Verify both logins

1. The controller loaded the OpenID settings and found Dex:

   ```sh
   kubectl --context downstream -n cattle-neuvector-system logs deploy/neuvector-controller-pod | grep -i -E 'openid|oidc' | tail
   ```

   `Failed to discover OpenID Connect endpoints` means the controller could not reach the issuer when it started (step 4); NeuVector then keeps its previous OpenID settings.

2. Login with OpenID assigns your group's role. Open `https://neuvector.example.com`, choose **Login with OpenID**, sign in to Rancher if asked, and check that NeuVector shows the role of your group. NeuVector's OpenID Connect settings page, under **Settings**, shows the issuer and client from `oidcinitcfg.yaml`.

3. Rancher single sign-on still signs you in. In Rancher, open the cluster and follow the NeuVector link; NeuVector opens through Rancher's proxy without a login page.

## Rollback

Delete the Dex release and namespace, `neuvector-secret`, and the `OIDCClient`. NeuVector keeps working with its admin account and Rancher single sign-on. To turn Login with OpenID off without removing anything, set `Enable: false` in `oidcinitcfg.yaml` and restart the controller.

## Troubleshooting

| Symptom | Cause | Fix |
| --- | --- | --- |
| "Authentication failed"; controller log `OpenID Connect code not present` | NeuVector points at Rancher directly, which refuses a request without PKCE. | Point `Issuer` at Dex, not at Rancher. |
| Controller log `Failed to discover OpenID Connect endpoints` | The controller cannot resolve or reach the issuer, or does not trust its certificate. | Step 4; restart the controller afterward. |
| Login works, but the user has no access | No `group_mapped_roles` entry matches, and `Default_Role` is empty. | Check the user's principals and the `groups` scope in Rancher's `OIDCClient` and in `Scopes`. |
| A change to `neuvector-secret` has no effect | The controller reads it only at start. | `kubectl -n cattle-neuvector-system rollout restart deploy/neuvector-controller-pod` |

Errors that Dex or Rancher's provider reports in any guide are listed under Known errors in the [Dex](../reference/dex.md#known-errors) and [Rancher OIDC provider](../reference/rancher-oidc-provider.md#known-errors) references.

## Sources

- NeuVector OIDC client, v5.7.0 (`share/auth/auth.go`): https://github.com/neuvector/neuvector/blob/v5.7.0/share/auth/auth.go
- NeuVector manager OpenID callback (`openId_auth`): https://github.com/neuvector/manager/blob/main/admin/src/main/scala/com/neu/api/authentication/OpenIdAuthApi.scala
- NeuVector, configuring with ConfigMaps and Secrets (`oidcinitcfg.yaml`): https://open-docs.neuvector.com/deploying/production/configmap
- Rancher NeuVector integration (support statement): https://documentation.suse.com/cloudnative/rancher-manager/v2.15/en/integrations/neuvector/overview.html
- Rancher charts index: https://charts.rancher.io/index.yaml
- Rancher `authorize.go`, v2.16.0: https://github.com/rancher/rancher/blob/v2.16.0/pkg/oidc/provider/authorize.go
- Kubernetes, adding entries to a pod's /etc/hosts: https://kubernetes.io/docs/tasks/network/customize-hosts-file-for-pods/
- Kubernetes, Service ClusterIP allocation and the static band: https://kubernetes.io/docs/concepts/services-networking/cluster-ip-allocation/
- Fleet kustomize post-render, v0.16.5: https://github.com/rancher/fleet/blob/v0.16.5/internal/helmdeployer/kustomize/kustomize.go

For every setting, see the [Dex reference](../reference/dex.md) and the [Rancher OIDC provider reference](../reference/rancher-oidc-provider.md).

## Validation

Run on 2026-12-22 with [`validation/validate.sh`](../../validation/validate.sh):

- `helm template` renders Rancher's NeuVector chart `110.0.5+up2.12.0` with [`neuvector/values.yaml`](../../manifests/neuvector/neuvector/values.yaml); `kustomize build` over that output, arranged as Fleet arranges it, adds the `hostAliases` entry to `neuvector-controller-pod`. `fleet apply -o -` packs all five bundles.
- Dex's values render with a `restricted` pod security context, and the pinned image runs them in podman. A login with the `neuvector` client, its secret and no PKCE, which is how NeuVector signs in, succeeds through Dex against a local stand-in for Rancher; Dex sent S256 upstream, and the ID token carries the stand-in's groups. The same client sent straight at the stand-in, without PKCE, is refused with `invalid_request`.

This configuration, with internal host names in place of the placeholders, runs in production with Rancher 2.15.3 and NeuVector 5.7.0. There, "Login with OpenID" signs users in through Dex, the admin role comes from a GitHub team mapped in `group_mapped_roles`, and Rancher single sign-on works beside it; the issuer is reached through the `hostAliases` pattern of step 4. NeuVector itself was not installed for this repository.
