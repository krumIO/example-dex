---
owner: Krumware platform engineering
version: 0.1.0
last_updated: 2026-12-22
---

# How to share one Dex between NeuVector, OpenEverest and Epinio

This guide runs one Dex for several apps on a cluster: one issuer (`https://dex.example.com`), one Rancher connector, one `OIDCClient` in Rancher, and one static client per app. NeuVector and OpenEverest sign in at the shared Dex directly. Epinio keeps the Dex its chart deploys, because Epinio's server is built around that Dex, and that Dex signs in at the shared one. The end of the guide weighs this layout against one Dex per app, as in scenarios 04 and 05.

The files in this folder:

- [`oidcclient.yaml`](oidcclient.yaml): the shared Dex's registration with Rancher.
- [`dex-values.yaml`](dex-values.yaml): the shared Dex, with Kubernetes storage, two replicas and three static clients.
- [`epinio-values.yaml`](epinio-values.yaml): Epinio chart 1.14.5 values that point Epinio's Dex at the shared Dex.

Contents: [Prerequisites](#prerequisites) · [Layout](#layout) · [1. Registration in Rancher](#1-registration-in-rancher) · [2. Secrets](#2-secrets) · [3. The shared Dex](#3-the-shared-dex) · [4. NeuVector and OpenEverest](#4-neuvector-and-openeverest) · [5. Epinio](#5-epinio) · [Verification](#verification) · [Shared or per-app Dex](#shared-or-per-app-dex) · [Removal](#removal) · [Validation](#validation) · [Sources](#sources)

## Prerequisites

- Everything listed in [scenario 03](../03-rancher-upstream-with-pkce#prerequisites).
- Permission to create cluster-scoped objects: with `kubernetes` storage, the chart creates a ClusterRole that lets Dex create its CRDs.
- NeuVector, OpenEverest and Epinio installed, or about to be, as in scenarios 04 and 05 and Epinio's own documentation.

## Layout

The following diagram shows which component signs in where. Every path ends at the shared Dex's one Rancher connector.

```mermaid
flowchart LR
    accTitle: One Dex shared by three apps
    accDescr: NeuVector signs in at the shared Dex as a confidential client and OpenEverest as a public client. Epinio's clients sign in at Epinio's own Dex, which signs in at the shared Dex as a confidential client. The shared Dex signs in at Rancher with PKCE.
    nv["NeuVector controller"] -- "client neuvector<br/>confidential" --> shared
    ev["OpenEverest UI (browser)"] -- "client openeverest<br/>public, PKCE, CORS" --> shared
    ecli["Epinio CLI, UI, API"] --> edex["Epinio's Dex<br/>auth.apps.example.com"]
    edex -- "client epinio<br/>confidential, connector shared-dex" --> shared
    shared["Shared Dex<br/>dex.example.com<br/>2 replicas, kubernetes storage"] -- "PKCE S256, client secret,<br/>groups" --> rancher["Rancher /oidc"]
```

*Figure 1. One Rancher client, one upstream configuration, three apps.*

## 1. Registration in Rancher

Register the shared Dex once, with [`oidcclient.yaml`](oidcclient.yaml), and copy its credentials into the namespace `dex` as in [scenario 03, steps 1 and 3](../03-rancher-upstream-with-pkce#1-dexs-registration-in-rancher). The `groups` scope serves all three apps.

## 2. Secrets

Besides `dex-rancher-oidc`, the shared Dex needs the secrets of its two confidential clients, in the Secret `dex-clients`:

```sh
kubectl --context downstream -n dex create secret generic dex-clients \
  --from-file=NEUVECTOR_CLIENT_SECRET=<(openssl rand -hex 32) \
  --from-file=EPINIO_CLIENT_SECRET=<(openssl rand -hex 32)
```

Each value also goes to its app: NeuVector reads its secret from `oidcinitcfg.yaml`, and Epinio's Dex from the Secret `dex-shared-oidc` in step 5. With External Secrets, keep each secret in one store item and read it into both namespaces.

## 3. The shared Dex

[`dex-values.yaml`](dex-values.yaml) differs from the single-app Dex of scenarios 04 and 05 in three ways:

- **Storage.** `kubernetes` keeps signing keys, refresh tokens and logins in progress in custom resources. Two replicas then share one set of keys; with `memory`, each replica would sign with keys of its own and an app could fetch keys from the wrong one.
- **Replicas.** Two, with a `PodDisruptionBudget` of one unavailable, because one Dex outage would now stop logins to three apps.
- **Clients.** `neuvector` (confidential), `openeverest` (public, with OpenEverest's origin in `web.allowedOrigins`), and `epinio` (confidential, for Epinio's Dex).

```sh
helm upgrade --install dex dex --repo https://charts.dexidp.io --version 0.26.0 \
  --kube-context downstream -n dex -f dex-values.yaml
kubectl --context downstream -n dex rollout status deploy/dex
```

Dex creates its CRDs (`*.dex.coreos.com`) the first time it starts.

## 4. NeuVector and OpenEverest

Follow [scenario 04](../04-neuvector) and [scenario 05](../05-openeverest) without their Dex steps, and with these changes:

- NeuVector's `oidcinitcfg.yaml`: `Issuer: https://dex.example.com`, `Client_ID: neuvector`, and the client secret read from `dex-clients` in the namespace `dex`. If the controller needs the `hostAliases` entry, give it `dex.example.com`.
- OpenEverest: `issuerUrl: https://dex.example.com` and `clientId: openeverest`, in the values for a new install or with `everestctl settings oidc configure` for an existing one.

## 5. Epinio

Epinio's server reads its Dex's issuer, endpoint and client secret from the Secret `dex-config`, which Epinio's chart renders together with Epinio's own static clients (`epinio-api`, `epinio-cli`, `epinio-ui`). Epinio therefore keeps that Dex, and [`epinio-values.yaml`](epinio-values.yaml) gives it one connector, to the shared Dex:

```yaml
dex:
  connectors:
    - type: oidc
      id: shared-dex
      name: Rancher
      config:
        issuer: https://dex.example.com
        clientID: epinio
        clientSecret: $SHARED_DEX_CLIENT_SECRET
        redirectURI: https://auth.apps.example.com/callback
        scopes: [profile, groups]
        insecureEnableGroups: true
        getUserInfo: true
        claimMapping:
          email: name
        promptType: ""
  rolesMapping:
    - connectorId: shared-dex
      groups:
        - id: "github_team://TEAM_ID"
          roles: [admin]
```

- `claimMapping.email: name`: Rancher issues no email, and Epinio names its users by email, so Epinio's Dex takes the Rancher display name from `name` instead.
- `promptType: ""`: Epinio's CLI asks for `offline_access`, and for such a login Dex's oidc connector would send `prompt=consent`, which makes the shared Dex show its approval page even with `skipApprovalScreen`. An empty prompt type sends no `prompt`.
- `rolesMapping`: Epinio roles for Rancher groups. The group IDs reach Epinio unchanged through both Dex instances. Users in no mapped group get Epinio's default `user` role.
- `staticPasswords: []` and `enablePasswordDB: false`: without them, the chart adds the local users `admin@epinio.io` and `epinio@epinio.io` with the password `password`.

Give Epinio's Dex the client secret, then install or upgrade Epinio, and restart its Dex, which reads its configuration only at start:

```sh
kubectl --context downstream -n epinio create secret generic dex-shared-oidc \
  --from-file=SHARED_DEX_CLIENT_SECRET=<(kubectl --context downstream -n dex get secret dex-clients \
      -o jsonpath='{.data.EPINIO_CLIENT_SECRET}' | base64 -d)
helm upgrade --install epinio epinio --repo https://epinio.github.io/helm-charts --version 1.14.5 \
  --kube-context downstream -n epinio -f epinio-values.yaml
kubectl --context downstream -n epinio rollout restart deploy/dex
```

Epinio's Dex pod must reach `https://dex.example.com` like the other apps do; the reachability notes of scenario 04, step 4, apply to it too.

Epinio's own Dex image, `ghcr.io/epinio/dex:v2.45.1-epinio-pkce`, is upstream Dex: its binary was built from a commit whose source tree is identical to dexidp/dex `master` of 2026-03-09, which Dex v2.46.0 contains. Nothing Epinio-specific is needed for this chain.

## Verification

1. The shared Dex serves its discovery document from both replicas:

   ```sh
   kubectl --context downstream -n dex get pods -l app.kubernetes.io/name=dex
   curl -s https://dex.example.com/.well-known/openid-configuration | jq -r .issuer
   ```

2. NeuVector and OpenEverest sign in, as in their own scenarios.

3. Epinio's CLI signs in through both Dex instances:

   ```sh
   epinio login --oidc https://epinio.apps.example.com
   epinio info
   epinio namespace list
   ```

   The browser goes to Epinio's Dex, then to the shared Dex, then to Rancher, and back without an approval page. `epinio info` reports `OIDC enabled: true`, and `epinio namespace list` works with the role your group maps to.

## Shared or per-app Dex

| | One shared Dex | One Dex per app |
| --- | --- | --- |
| Rancher `OIDCClient` resources and secrets to rotate | One | One per app |
| Upstream change (for example Google instead of Rancher) | One configuration | Every Dex |
| Effect of a Dex outage or a bad change | Every app's login stops | One app's login stops |
| Restarts | Each client change restarts the shared Dex, for all apps | Each Dex restarts alone |
| Storage and RBAC | `kubernetes` storage for two replicas: CRDs and a ClusterRole | `memory`, one replica, no Kubernetes API access |
| Who owns the configuration | One values file that several app teams change | Each app's team |
| Single sign-on between apps | No more than per-app: Dex keeps no browser session by default, so the Rancher session is what spares a second password | Same |

Rancher's session gives users single sign-on across apps either way, so sharing Dex buys fewer moving parts on the Rancher side at the cost of a larger blast radius. A shared Dex fits a cluster run by one platform team; per-app Dex fits apps run by different teams, or an app that must keep working while another app's Dex is changed.

Epinio's own Dex is not a good shared Dex. Its chart writes `web.allowedOrigins` from the Rancher URL only and refuses a `web` key in `dex.extraConfig`, so browser apps such as OpenEverest cannot get CORS headers from it. Confidential clients such as NeuVector could use it through `dex.extraStaticClients`, but every change then goes through Epinio's chart and restarts Epinio's logins.

## Removal

Point each app back at its own Dex, or at none, before you remove the shared Dex. Then uninstall it, delete its Secrets and the `OIDCClient`, and delete the CRDs Dex created if no other Dex uses them:

```sh
helm uninstall dex --kube-context downstream -n dex
kubectl --context downstream get crd -o name | grep dex.coreos.com
```

## Validation

Run on 2026-12-22 with [`validation/validate.sh`](../../validation):

- `helm template` renders [`dex-values.yaml`](dex-values.yaml) with a `restricted` pod security context, and Epinio chart 1.14.5 with [`epinio-values.yaml`](epinio-values.yaml); the rendered `dex-config` Secret carries the `shared-dex` connector.
- In podman, with storage switched to `memory` because `kubernetes` storage needs a cluster: the shared Dex starts with its connector to a local stand-in for Rancher; the `neuvector` client signs in without PKCE and the `openeverest` client with PKCE and no secret. Epinio's Dex then ran with Epinio's own image and the configuration Epinio's chart rendered, and a login with the `epinio-cli` client went through Epinio's Dex, the shared Dex and the stand-in without an approval page: the ID token from Epinio's Dex carried the stand-in's groups and the display name as `email`.

Not run: the shared Dex with `kubernetes` storage and two replicas, Epinio's server, and a refresh of an Epinio CLI token through the chain.

## Sources

- Dex storage options: https://dexidp.io/docs/configuration/storage/
- Dex OIDC connector: https://dexidp.io/docs/connectors/oidc/
- Epinio Helm chart, `templates/dex.yaml` and `values.yaml`: https://github.com/epinio/helm-charts/tree/main/chart/epinio
- Epinio server, Dex configuration from `dex-config`: https://github.com/epinio/epinio/blob/main/internal/api/v1/middleware/authentication.go
- Epinio CLI, `epinio login --oidc`: https://github.com/epinio/epinio/blob/main/internal/cli/cmd/login.go
- Epinio's Dex fork: https://github.com/epinio/dex
- Dex chart `podDisruptionBudget` and `rbac` values: https://github.com/dexidp/helm-charts/blob/master/charts/dex/values.yaml
