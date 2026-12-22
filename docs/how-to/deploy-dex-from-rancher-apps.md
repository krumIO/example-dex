<!--
owner: Krumware platform engineering
version: 0.1.0
last_updated: 2026-12-22
docs_standard: STD-010
docs_standard_version: 0.0.1
-->

# How to deploy Dex from Rancher Apps

This guide installs Dex on a downstream cluster through Rancher's **Apps** pages, with Rancher's own OIDC provider as Dex's upstream. You add the Dex chart repository, create a namespace that enforces the [Pod Security Standard](https://kubernetes.io/docs/concepts/security/pod-security-standards/) `restricted`, register Dex with Rancher, store Rancher's client credentials in a Secret, and install Dex chart 0.26.0 with [`values.yaml`](../../manifests/rancher-apps/values.yaml).

[The Rancher upstream guide](authenticate-apps-with-rancher-through-dex.md) explains every Dex setting in these values. For more than one cluster, [the Fleet guide](deploy-dex-with-fleet.md) installs the same file with Fleet.

Contents: [Prerequisites](#prerequisites) · [1. Add the chart repository](#1-add-the-chart-repository) · [2. Create the namespace](#2-create-the-namespace) · [3. Register Dex in Rancher](#3-register-dex-in-rancher) · [4. Copy Rancher's credentials](#4-copy-ranchers-credentials) · [5. Install the chart](#5-install-the-chart) · [6. Verify the login](#6-verify-the-login) · [Variations](#variations) · [Rollback](#rollback) · [Troubleshooting](#troubleshooting) · [Sources](#sources) · [Validation](#validation)

## Prerequisites

- Rancher 2.14 or later with the `oidc-provider` feature flag active (**Global Settings**, then **Feature Flags**; on by default only in Rancher Prime).
- A downstream cluster with an ingress controller, and a host name for Dex (`dex.example.com` here) that resolves to it.
- A TLS certificate for that host name in the Secret `dex-tls` in the `dex` namespace, from cert-manager or your own CA. If your ingress controller serves a default certificate that covers the name, remove `ingress.tls` from the values instead.
- kubectl contexts for Rancher's management cluster (`rancher-local` below) and the downstream cluster (`downstream`).

Run every command from the root of this repository.

The screenshots come from Rancher 2.16.0, where the cluster is called `local`; labels differ in earlier versions. Their colors mean:

| Color | Meaning |
| --- | --- |
| Magenta, with a pointer | The control to click next |
| Blue | A field to set; dashed blue is something to check |
| Amber | The same field after the change |
| Gray, with a cross | Leave it alone |

## 1. Add the chart repository

1. In Rancher, open the downstream cluster, then select **Apps**, then **Repositories**.
2. Click **Add Repository**. The button is at the top right:

   ![Rancher's Repositories page with the Add Repository button highlighted at the top right](images/deploy-dex-from-rancher-apps/01-repositories.png)

   *The magenta outline marks **Add Repository**.*

3. Keep the target **Helm Repository**, and fill in:

   | Field | Value |
   | --- | --- |
   | Name | `dex` |
   | Index URL | `https://charts.dexidp.io` |

4. Click **Add Repository**. The completed form:

   ![The Add Repository form with Helm Repository selected, name dex and index URL https://charts.dexidp.io](images/deploy-dex-from-rancher-apps/02-add-repository.png)

   *Amber marks the two fields that were filled in; every other field keeps its default.*

Rancher stores the repository as a cluster-scoped `ClusterRepo` ([Rancher's documentation](https://documentation.suse.com/cloudnative/rancher-manager/v2.15/en/cluster-admin/helm-charts-in-rancher/helm-charts-in-rancher.html)), and [`clusterrepo.yaml`](../../manifests/rancher-apps/clusterrepo.yaml) is the same object if you prefer kubectl:

```sh
kubectl --context downstream apply -f manifests/rancher-apps/clusterrepo.yaml
```

The chart appears only after Rancher has downloaded the index. Check that it has:

```sh
kubectl --context downstream get clusterrepo dex -o jsonpath='{.status.conditions[?(@.type=="Downloaded")].status}{"\n"}'
```

Expected: `True`.

## 2. Create the namespace

Create the namespace before the install, with the [labels](https://kubernetes.io/docs/concepts/security/pod-security-admission/) that make the Pod Security admission controller enforce `restricted`. Rancher's install form can create a namespace, but without these labels.

```sh
kubectl --context downstream apply -f manifests/rancher-apps/namespace.yaml
```

In the UI, the same result is **Cluster**, then **Projects/Namespaces**, then **Create Namespace**, name `dex`, with the labels from [`namespace.yaml`](../../manifests/rancher-apps/namespace.yaml) added under **Labels & Annotations**.

## 3. Register Dex in Rancher

Dex signs in at Rancher as an [OIDC client](https://documentation.suse.com/cloudnative/rancher-manager/v2.16/en/rancher-admin/users/authn-and-authz/configure-oidc-provider.html). Create the client on Rancher's management cluster with [`oidcclient.yaml`](../../manifests/rancher-apps/oidcclient.yaml), which lists Dex's callback and the `groups` scope:

```sh
kubectl --context rancher-local apply -f manifests/rancher-apps/oidcclient.yaml
```

The form under **Users & Authentication**, then **OIDC Apps**, then **Add Application** creates the same kind of object but has [no field for scopes](https://github.com/rancher/dashboard/blob/master/shell/edit/management.cattle.io.oidcclient.vue); without `spec.scopes`, Rancher issues no `groups` claim. [The Rancher upstream guide, step 1](authenticate-apps-with-rancher-through-dex.md#1-register-dex-in-rancher) explains the fields.

## 4. Copy Rancher's credentials

Dex reads Rancher's client ID and secret from the Secret `dex-rancher-oidc`. Copy both from Rancher without printing the secret:

```sh
CLIENT_ID=$(kubectl --context rancher-local get oidcclient dex -o jsonpath='{.status.clientID}')
kubectl --context downstream -n dex create secret generic dex-rancher-oidc \
  --from-literal=RANCHER_OIDC_CLIENT_ID="$CLIENT_ID" \
  --from-file=RANCHER_OIDC_CLIENT_SECRET=<(kubectl --context rancher-local -n cattle-oidc-client-secrets \
      get secret "$CLIENT_ID" -o jsonpath='{.data.client-secret-1}' | base64 -d)
```

The values mount this Secret with a non-optional `envFrom`, so Dex's pod waits in `CreateContainerConfigError` if you install before it exists, and starts once it does.

## 5. Install the chart

If Rancher's own certificate comes from a private CA, prepare [that variation](#rancher-with-a-private-ca) first; Dex cannot start without it.

1. Replace `dex.example.com` and `rancher.example.com` in your copy of [`values.yaml`](../../manifests/rancher-apps/values.yaml), and set `ingress.className` to your ingress class.
2. Select **Apps**, then **Charts**, and search for `dex`. Open the chart from the `dex` repository. The search finds one chart:

   ![The Charts page filtered by dex, showing one chart, dex 0.26.0](images/deploy-dex-from-rancher-apps/03-chart-search.png)

   *Click anywhere on the card to open it.*

3. Check that the version is **0.26.0**, and click **Install this version**. The chart's page:

   ![The dex chart page with version 0.26.0 and the Install this version button highlighted](images/deploy-dex-from-rancher-apps/04-chart-detail.png)

   *The dashed outline marks the version. The page names Dex 2.46.0, the chart's default; the values install 2.46.1.*

4. Set **Namespace** to `dex`, the namespace from step 2, and **Name** to `dex`. Click **Next**. The wizard's first page:

   ![The Metadata page of the install wizard with namespace dex and name dex](images/deploy-dex-from-rancher-apps/05-install-metadata.png)

   *Select the existing namespace from the list, so that its labels stay in force.*

5. The second page has two editors. **Chart values** on the left holds the [chart's defaults](https://github.com/dexidp/helm-charts/tree/master/charts/dex); **Your values** on the right is empty. Before the change:

   ![The Values page with the chart's defaults on the left and an empty Your values editor on the right](images/deploy-dex-from-rancher-apps/06-values-before.png)

   *Blue marks the editor to paste into; leave the gray one alone.*

6. Paste the whole `values.yaml` into **Your values**, and click **Install**. After the change:

   ![The Values page with values.yaml pasted on the right and the changed lines shaded on the left](images/deploy-dex-from-rancher-apps/07-values-after.png)

   *Amber marks the pasted file. Rancher shades the lines it changes in the chart's values.*

7. Select **Apps**, then **Installed Apps**, and wait until `dex` is **Deployed**. The finished install:

   ![The Installed Apps page listing dex, chart dex:0.26.0, in state Deployed](images/deploy-dex-from-rancher-apps/08-installed-apps.png)

   *On Rancher 2.16.0 the app stays in **Pending-Install** until Dex's pod is ready.*

To install from the command line instead, with the same result:

```sh
helm upgrade --install dex dex --repo https://charts.dexidp.io --version 0.26.0 \
  --kube-context downstream -n dex -f manifests/rancher-apps/values.yaml
```

## 6. Verify the login

1. Wait for the pod and read the issuer from Dex's discovery document:

   ```sh
   kubectl --context downstream -n dex rollout status deploy/dex
   curl -s https://dex.example.com/.well-known/openid-configuration | jq -r .issuer
   ```

   Expected: `deployment "dex" successfully rolled out`, then `https://dex.example.com`. If `jq` reports a parse error instead, the ingress controller has not picked Dex up yet; repeat the `curl` after a few seconds.

2. Confirm that Dex sends Rancher a PKCE challenge, with the commands in [the Rancher upstream guide, verification step 2](authenticate-apps-with-rancher-through-dex.md#8-verify-the-login).
3. Sign in once with the `login-check` client:

   ```sh
   python3 tools/login-check.py --issuer https://dex.example.com
   ```

4. Open the URL it prints in a browser on the same machine, and sign in to Rancher if asked. The browser shows `Login finished. Return to the terminal.`, and the terminal prints the token's claims, with `"iss": "https://dex.example.com"`.
5. Check `groups` with a user whose groups come from Rancher's external authentication provider, such as GitHub. A user with no groups in Rancher, such as the local `admin`, gets a token without the claim.

## Variations

### Rancher with a private CA

Rancher generates its own CA unless you give it a certificate. Dex then refuses Rancher's certificate and exits. [`private-ca-values.yaml`](../../manifests/rancher-apps/private-ca-values.yaml) mounts the CA into Dex's pod and adds it to the CAs Dex trusts.

1. After step 2, copy the CA from Rancher into the `dex` namespace:

   ```sh
   kubectl --context rancher-local get settings.management.cattle.io cacerts -o jsonpath='{.value}' > rancher-ca.crt
   kubectl --context downstream -n dex create configmap rancher-ca --from-file=ca.crt=rancher-ca.crt
   ```

2. In step 5, replace `volumes` and `volumeMounts` in your copy of `values.yaml` with those of `private-ca-values.yaml`, and add its `env`. On the command line, pass both files instead:

   ```sh
   helm upgrade --install dex dex --repo https://charts.dexidp.io --version 0.26.0 \
     --kube-context downstream -n dex \
     -f manifests/rancher-apps/values.yaml -f manifests/rancher-apps/private-ca-values.yaml
   ```

If Dex's own certificate comes from a private CA too, name that CA's file in step 6: `curl --cacert <file>`, and `SSL_CERT_FILE=<file>` before `python3`.

### Rancher with a single values editor

Rancher 2.14.3 shows one editor that already holds the chart's defaults. Do not paste `values.yaml` over it: Rancher sends every key missing from the editor as an explicit `null`, which can break the chart's templates. The [HAMi example](https://github.com/krumIO/example-hami/tree/main/scenarios/deploy-from-rancher-apps) shows that failure. Change each key that `values.yaml` sets in place, and leave every other line as it is.

## Rollback

1. In Rancher, select **Apps**, then **Installed Apps**. Open the menu at the end of the `dex` row and click **Delete**. The row's menu:

   ![The Installed Apps page with the row menu of dex open and Delete highlighted](images/deploy-dex-from-rancher-apps/09-delete-app.png)

   *The magenta outline marks **Delete**.*

   Confirm with **Delete**. The confirmation:

   ![A dialog asking to confirm the deletion of the installed app dex](images/deploy-dex-from-rancher-apps/10-confirm-delete.png)

   *This removes the Helm release and leaves the namespace and the Secrets you created.*

   Deleting the `App` object with kubectl is not the same. It removes Rancher's record and leaves the Helm release running; if that happened, remove the release with Helm:

   ```sh
   helm uninstall dex --kube-context downstream -n dex
   ```

2. Remove what this guide created outside the release:

   ```sh
   kubectl --context downstream delete namespace dex
   kubectl --context downstream delete clusterrepo dex
   kubectl --context rancher-local delete oidcclient dex
   ```

## Troubleshooting

| Symptom | Cause | Fix |
| --- | --- | --- |
| The chart is missing from **Apps**, then **Charts** | The index has not downloaded. | Check the `Downloaded` condition (step 1), or refresh the repository from **Apps**, then **Repositories**. |
| The install fails with a template error naming a key you did not touch | In a [single values editor](#rancher-with-a-single-values-editor), a key was deleted and sent as `null`. | Start the install again and change values in place only. |
| The app stays in **Pending-Install**, and Dex's log ends with `certificate signed by unknown authority` | Rancher's certificate comes from a private CA. | Delete the app, wait as in the next row, and install with the [private CA variation](#rancher-with-a-private-ca). |
| After a failed install was deleted and repeated, `helm get values` shows the first attempt's values | The first Helm operation was still waiting for a ready pod, and recorded its own values once the second install's pod was ready. | Before installing again, wait until no `helm-operation` pod is running (`kubectl --context downstream get pods -A`). To repair the record, delete the app and install once more. |
| The pod is rejected with `violates PodSecurity "restricted:latest"` | A security setting from the table was not applied. | Compare the pod's `securityContext` with `values.yaml`. |
| The pod stays in `CreateContainerConfigError` | The Secret `dex-rancher-oidc` does not exist in `dex`. | Run step 4. |

Errors that Dex or Rancher's provider reports in any guide are listed under Known errors in the [Dex](../reference/dex.md#known-errors) and [Rancher OIDC provider](../reference/rancher-oidc-provider.md#known-errors) references.

## Sources

- Rancher, Helm charts and apps: https://documentation.suse.com/cloudnative/rancher-manager/v2.15/en/cluster-admin/helm-charts-in-rancher/helm-charts-in-rancher.html
- Rancher, Configure Rancher as an OIDC provider: https://documentation.suse.com/cloudnative/rancher-manager/v2.16/en/rancher-admin/users/authn-and-authz/configure-oidc-provider.html
- Kubernetes Pod Security Standards: https://kubernetes.io/docs/concepts/security/pod-security-standards/
- Kubernetes Pod Security admission labels: https://kubernetes.io/docs/concepts/security/pod-security-admission/
- Dex Helm chart: https://github.com/dexidp/helm-charts/tree/master/charts/dex
- HAMi on Rancher Apps (single values editor): https://github.com/krumIO/example-hami/tree/main/scenarios/deploy-from-rancher-apps
- Rancher dashboard, OIDC client form: https://github.com/rancher/dashboard/blob/master/shell/edit/management.cattle.io.oidcclient.vue

For every setting, see the [Dex reference](../reference/dex.md) and the [Rancher OIDC provider reference](../reference/rancher-oidc-provider.md).

## Validation

Run on 2026-12-22:

- `helm template` with chart 0.26.0 renders [`values.yaml`](../../manifests/rancher-apps/values.yaml) with the image pinned by digest and a `restricted` pod security context ([`validation/validate.sh`](../../validation/validate.sh)).
- The pinned image runs the rendered configuration in podman under the same restrictions. A complete login through it, against a local stand-in for Rancher, returns an ID token from Dex with the stand-in's groups, after Dex sent an S256 challenge upstream.
- On a Harvester (RKE2) cluster managed by Rancher 2.15.3, in a namespace labeled as in [`namespace.yaml`](../../manifests/rancher-apps/namespace.yaml), Dex was installed through the catalog install action that Rancher's **Install** button calls:
  - The repository, added as a `ClusterRepo`, indexed chart 0.26.0.
  - Rancher's Helm operation pod ran in that namespace and completed under `restricted` enforcement, and the app reached `deployed`.
  - Dex ran as UID 1001 with the image pinned by digest.
  - Its discovery document, fetched through the ingress, named `https://dex.example.com`.
  - `/auth` redirected to `/oidc/authorize` with `code_challenge_method=S256` and `scope=openid profile groups`.
  - For this test the connector pointed at that Rancher's real issuer, because Dex exits when no connector can start.

- On a single-node RKE2 v1.36.8 cluster running Rancher 2.16.0, with Rancher's self-generated CA and Traefik, through the browser. The cluster was Rancher's own (`local`), so it served as both clusters of this guide:
  - Steps 1 and 5 and the deletion in Rollback were performed in the UI, and the screenshots come from that run. The namespace, the OIDC client and the Secret were created with the kubectl commands.
  - With `values.yaml` alone, the app stayed in **Pending-Install** and Dex exited with `certificate signed by unknown authority`. With the private CA variation, the app reached **Deployed**, from the wizard and from the command line.
  - A complete login through `tools/login-check.py` returned an ID token issued by Dex for Rancher's local `admin`, after an S256 challenge to Rancher's real provider. The token had no `groups`: Rancher resolved none for that local user, also after it was added to a local group.
  - The Rollback commands removed everything this guide creates.

Not run: creating the namespace in the UI; a downstream cluster on Rancher 2.16.0; the wizard on Rancher 2.14 and 2.15; Rancher with a publicly trusted certificate in the wizard; and groups from an external authentication provider through this Dex.
