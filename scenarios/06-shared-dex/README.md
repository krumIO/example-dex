# How to share one Dex between NeuVector, OpenEverest and Epinio

This guide runs one Dex for several apps on a cluster: one issuer (`https://dex.example.com`), one Rancher connector, one `OIDCClient` in Rancher, and one static client per app. NeuVector and OpenEverest sign in at the shared Dex directly. Epinio keeps the Dex its chart deploys, because Epinio's server is built around that Dex, and that Dex signs in at the shared one. The [README](../../README.md#one-dex-or-several) weighs this layout against one Dex per app, as in scenarios [04](../04-neuvector) and [05](../05-openeverest).

Files in this folder:

- [`oidcclient.yaml`](oidcclient.yaml): the shared Dex's registration with Rancher.
- [`dex-values.yaml`](dex-values.yaml): the shared Dex, with Kubernetes storage, two replicas and three static clients.
- [`epinio-values.yaml`](epinio-values.yaml): Epinio chart 1.14.5 values that point Epinio's Dex at the shared Dex.

Contents: [Prerequisites](#prerequisites) · [Layout](#layout) · [1. Registration in Rancher](#1-registration-in-rancher) · [2. Secrets](#2-secrets) · [3. The shared Dex](#3-the-shared-dex) · [4. NeuVector and OpenEverest](#4-neuvector-and-openeverest) · [5. Epinio](#5-epinio) · [Verification](#verification) · [Removal](#removal) · [Validation](#validation) · [Sources](#sources)

## Prerequisites

- Everything listed in [scenario 03](../03-rancher-upstream-with-pkce#prerequisites).
- Permission to create cluster-scoped objects, because with `kubernetes` storage the chart creates a ClusterRole that lets Dex create its CRDs.
- NeuVector, OpenEverest and Epinio installed, or about to be, as in scenarios [04](../04-neuvector) and [05](../05-openeverest) and [Epinio's documentation](https://docs.epinio.io/).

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

[`dex-values.yaml`](dex-values.yaml) differs from the single-app Dex of scenarios [04](../04-neuvector) and [05](../05-openeverest) in three ways:

- The [`kubernetes` storage type](https://dexidp.io/docs/configuration/storage/) keeps signing keys, refresh tokens and logins in progress in custom resources. Two replicas then share one set of keys; with `memory`, each replica would sign with keys of its own and an app could fetch keys from the wrong one.
- Two replicas run, with a [`PodDisruptionBudget`](https://github.com/dexidp/helm-charts/blob/master/charts/dex/values.yaml) of one unavailable, because one Dex outage would now stop logins to three apps.
- Three clients are defined: `neuvector` (confidential), `openeverest` (public, with OpenEverest's origin in `web.allowedOrigins`), and `epinio` (confidential, for Epinio's Dex).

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

Epinio's server [reads its Dex's issuer, endpoint and client secret](https://github.com/epinio/epinio/blob/main/internal/api/v1/middleware/authentication.go) from the Secret `dex-config`, which [Epinio's chart](https://github.com/epinio/helm-charts/tree/main/chart/epinio) renders together with Epinio's own static clients (`epinio-api`, `epinio-cli`, `epinio-ui`). For that reason, Epinio keeps that Dex, and [`epinio-values.yaml`](epinio-values.yaml) gives it one [`oidc` connector](https://dexidp.io/docs/connectors/oidc/), to the shared Dex:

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
- `promptType: ""`: Epinio's CLI asks for `offline_access`, and for such a login Dex's `oidc` connector would send `prompt=consent`, which makes the shared Dex show its approval page even with `skipApprovalScreen`. An empty prompt type sends no `prompt`.
- `rolesMapping`: Epinio's Dex maps Rancher groups to Epinio roles. The group IDs reach Epinio unchanged through both Dex instances. Users in no mapped group get Epinio's default `user` role.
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

Epinio's Dex pod must reach `https://dex.example.com` like the other apps do; the reachability notes of [scenario 04](../04-neuvector), step 4, apply to it too.

The image Epinio's chart deploys, `ghcr.io/epinio/dex:v2.45.1-epinio-pkce`, is built from upstream Dex code ([reference](../../docs/reference.md#pinned-versions)), so nothing Epinio-specific is needed for this chain.

## Verification

1. The shared Dex serves its discovery document from both replicas:

   ```sh
   kubectl --context downstream -n dex get pods -l app.kubernetes.io/name=dex
   curl -s https://dex.example.com/.well-known/openid-configuration | jq -r .issuer
   ```

2. NeuVector and OpenEverest sign in, as in the verification steps of [scenario 04](../04-neuvector#verification) and [scenario 05](../05-openeverest#verification).

3. Epinio's CLI ([`login.go`](https://github.com/epinio/epinio/blob/main/internal/cli/cmd/login.go)) signs in through both Dex instances:

   ```sh
   epinio login --oidc https://epinio.apps.example.com
   epinio info
   epinio namespace list
   ```

   The browser goes to Epinio's Dex, then to the shared Dex, then to Rancher, and back without an approval page. `epinio info` reports `OIDC enabled: true`, and `epinio namespace list` works with the role your group maps to.

## Removal

1. Point each app back at its own Dex, or at none.
2. Uninstall the shared Dex, and delete its Secrets and the `OIDCClient`:

   ```sh
   helm uninstall dex --kube-context downstream -n dex
   kubectl --context downstream -n dex delete secret dex-rancher-oidc dex-clients
   kubectl --context rancher-local delete oidcclient dex
   ```

3. If no other Dex in the cluster uses them, delete the CRDs Dex created:

   ```sh
   kubectl --context downstream get crd -o name | grep 'dex.coreos.com' \
     | xargs kubectl --context downstream delete
   ```

## Validation

Run on 2026-12-22 with [`validation/validate.sh`](../../validation):

- `helm template` renders [`dex-values.yaml`](dex-values.yaml) with a `restricted` pod security context, and Epinio chart 1.14.5 with [`epinio-values.yaml`](epinio-values.yaml); the rendered `dex-config` Secret carries the `shared-dex` connector.
- In podman, with storage switched to `memory` because `kubernetes` storage needs a cluster:
  - The shared Dex starts with its connector to a local stand-in for Rancher.
  - `neuvector` signs in without PKCE, and `openeverest` with PKCE and no secret.
  - Epinio's Dex runs with Epinio's own image and the configuration Epinio's chart renders. A login with the `epinio-cli` client goes through Epinio's Dex, the shared Dex and the stand-in without an approval page, and the ID token from Epinio's Dex carries the stand-in's groups and the display name as `email`.

Not run: the shared Dex with `kubernetes` storage and two replicas, Epinio's server, and a refresh of an Epinio CLI token through the chain.

## Sources

- Dex storage options: https://dexidp.io/docs/configuration/storage/
- Dex OIDC connector: https://dexidp.io/docs/connectors/oidc/
- Epinio Helm chart, `templates/dex.yaml` and `values.yaml`: https://github.com/epinio/helm-charts/tree/main/chart/epinio
- Epinio server, Dex configuration from `dex-config`: https://github.com/epinio/epinio/blob/main/internal/api/v1/middleware/authentication.go
- Epinio CLI, `epinio login --oidc`: https://github.com/epinio/epinio/blob/main/internal/cli/cmd/login.go
- Dex chart `podDisruptionBudget` and `rbac` values: https://github.com/dexidp/helm-charts/blob/master/charts/dex/values.yaml
