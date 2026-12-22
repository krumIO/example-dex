---
owner: Krumware platform engineering
version: 0.1.0
last_updated: 2026-12-22
---

# example-dex

[Dex](https://dexidp.io) is an OpenID Connect (OIDC) provider that does not keep users of its own: it signs people in through another identity provider, which Dex calls a connector, and issues its own tokens to the apps registered with it. This repository runs Dex in Rancher-managed Kubernetes clusters and places it between an identity provider (Rancher, or Google Workspace) and apps that need a login: NeuVector, OpenEverest and Epinio.

The repository is Kubernetes-focused: Helm values, plain manifests, Rancher Apps and Fleet. Every scenario keeps secrets out of git, pins its chart and image versions, and runs Dex under the Pod Security Standard `restricted`.

> Written for Dex v2.46.1 (Helm chart 0.26.0), Rancher 2.15 and 2.16, NeuVector 5.7.0, OpenEverest 1.18.0 and Epinio 1.14.5, the current releases on 2026-12-22. [`docs/reference.md`](docs/reference.md) lists every pinned version and the source behind each claim. Each scenario ends with a Validation section that states what was run and what was not.

Contents: [Dex between Rancher and apps](#dex-between-rancher-and-apps) · [Scenarios](#scenarios) · [Prerequisites](#prerequisites) · [Placeholders](#placeholders) · [Repository layout](#repository-layout) · [Validation](#validation) · [Sources](#sources)

## Dex between Rancher and apps

Rancher 2.12 and later can act as an OIDC provider for other apps: you register each app as an `OIDCClient` resource, and users sign in with the same account they use for Rancher, whatever Rancher authenticates against (GitHub, Active Directory, Keycloak and others). Rancher's provider is strict in four ways, all visible in its source (`pkg/oidc/provider` in rancher/rancher):

- It issues an authorization code only for a request that carries a PKCE challenge with the method `S256`. A request without one is sent back with `invalid_request`.
- It requires the client secret at its token endpoint, PKCE or not. Every client is confidential; there is no public client.
- It puts a `groups` claim in tokens only for a client whose `OIDCClient` lists `groups` in `spec.scopes` (Rancher 2.14 and later), and its discovery document does not advertise that scope.
- It sends no usable CORS headers, so a browser cannot read its endpoints from another origin.

Two kinds of app fail against it. NeuVector 5.7.0's OIDC client sends no PKCE challenge, so Rancher refuses the login at the first step. OpenEverest's UI is a browser app with no client secret, so Rancher refuses it at the token exchange. Dex fixes both by sitting in the middle: towards Rancher it is a confidential client that uses PKCE, and towards each app it offers the kind of client that app supports.

The following diagram shows the login path for one app. In it, the browser meets Dex twice and Rancher once, and only Dex talks to Rancher's token endpoint.

```mermaid
sequenceDiagram
    accTitle: Login through Dex with Rancher as the upstream provider
    accDescr: The app sends the browser to Dex. Dex sends it to Rancher with an S256 PKCE challenge. Rancher returns a code to Dex, Dex exchanges it with its client secret and verifier, then returns its own code to the app, which exchanges it at Dex for an ID token with groups.
    participant B as Browser
    participant A as App (NeuVector, OpenEverest, Epinio)
    participant D as Dex
    participant R as Rancher /oidc
    B->>A: Open the app
    A-->>B: Redirect to Dex /auth
    B->>D: GET /auth (client_id=app)
    D-->>B: Redirect to Rancher with code_challenge (S256)
    B->>R: GET /oidc/authorize (signed in to Rancher)
    R-->>B: Redirect to Dex /callback with a code
    B->>D: GET /callback
    D->>R: POST /oidc/token (client secret + code_verifier)
    R-->>D: ID token with groups
    D-->>B: Redirect to the app with Dex's code
    B->>A: Callback
    A->>D: POST /token (app's secret, or PKCE for a public client)
    D-->>A: ID token issued by Dex, groups included
```

*Figure 1. Dex holds Rancher's client secret and performs PKCE towards Rancher; the app only ever talks to Dex.*

The same arrangement works with Google Workspace in place of Rancher ([scenario 07](scenarios/07-google-workspace)), and one Dex can serve several apps ([scenario 06](scenarios/06-shared-dex)).

## Scenarios

| Scenario | What it covers |
| --- | --- |
| [01-deploy-from-rancher-apps](scenarios/01-deploy-from-rancher-apps) | Install Dex through Rancher's **Apps** pages: the chart repository, a restricted namespace, the Secret, and the values editor. |
| [02-deploy-with-fleet](scenarios/02-deploy-with-fleet) | The same Dex through Fleet: `fleet.yaml`, External Secrets for the client secret, `dependsOn`, and the management-cluster bundle for the `OIDCClient`. |
| [03-rancher-upstream-with-pkce](scenarios/03-rancher-upstream-with-pkce) | The configuration the first two install, explained: Rancher as Dex's upstream, `pkceChallenge`, the `groups` scope, CORS, and confidential versus public clients. |
| [04-neuvector](scenarios/04-neuvector) | NeuVector's "Login with OpenID" through a Dex of its own, next to Rancher's single sign-on link, with group-to-role mapping and the issuer-reachability pattern. |
| [05-openeverest](scenarios/05-openeverest) | OpenEverest's UI, a public PKCE client, through Dex, with group-based RBAC. |
| [06-shared-dex](scenarios/06-shared-dex) | One Dex for NeuVector, OpenEverest and Epinio, and the trade-offs against one Dex per app. |
| [07-google-workspace](scenarios/07-google-workspace) | Google Workspace as the upstream provider, with group membership read from the Admin SDK. |

Read scenario 03 before scenarios 01 and 02 if you want to know what each value does; 01 and 02 install the same [values file](scenarios/01-deploy-from-rancher-apps/values.yaml) and only differ in how it reaches the cluster. Scenarios 04 to 07 each stand alone and link back for the shared steps.

## Prerequisites

Every scenario that uses Rancher as the upstream provider needs:

- Rancher 2.14 or later, for the `spec.scopes` field and the `groups` claim. The scenarios were written against Rancher 2.15.
- Rancher's `oidc-provider` feature flag active, under **Global Settings > Feature Flags**. It is on by default in Rancher Prime and off by default in community Rancher.
- kubectl access to Rancher's management cluster (`local`), where `OIDCClient` resources live, and to the downstream cluster that runs Dex.
- A DNS name for Dex that browsers resolve, served by the downstream cluster's ingress controller with a certificate that browsers and the apps' containers trust.

Scenario 02 also needs the [External Secrets Operator](https://external-secrets.io) and a `ClusterSecretStore`; the other scenarios show both an `ExternalSecret` and the `kubectl create secret` command that does the same job by hand.

## Placeholders

The manifests use these names. Replace them before you apply anything.

| Placeholder | Meaning |
| --- | --- |
| `rancher.example.com` | Your Rancher server URL. Rancher's issuer is `https://rancher.example.com/oidc`. |
| `dex.example.com` | Dex's host name in scenarios 01, 02, 03, 06 and 07. |
| `neuvector-dex.example.com`, `everest-dex.example.com` | The dedicated Dex instances of scenarios 04 and 05. |
| `neuvector.example.com`, `everest.example.com` | NeuVector's console and OpenEverest's UI. |
| `apps.example.com` | Epinio's domain: its API at `epinio.apps.example.com`, its own Dex at `auth.apps.example.com`. |
| `github_team://TEAM_ID` | A Rancher group principal; scenario 03 shows how to find yours. |
| `secret-store`, `secret-store-write` | Your `ClusterSecretStore` names, for reading and for `PushSecret`. |
| `c-xxxxx`, `client-xxxxxxxxxx` | A Rancher cluster ID and a Rancher-generated OIDC client ID. |
| `10.43.0.44`, `10.43.0.45` | Fixed ClusterIPs in RKE2's default service range, for scenarios 04 and 05. |

## Repository layout

```text
docs/reference.md                        # versions, Rancher provider behavior, Dex settings, sources
scenarios/01-deploy-from-rancher-apps/   # Rancher Apps: ClusterRepo, Namespace, OIDCClient, values
scenarios/02-deploy-with-fleet/          # Fleet bundles: dex/, secrets/, rancher/
scenarios/03-rancher-upstream-with-pkce/ # Dex configuration explained; confidential and public clients
scenarios/04-neuvector/                  # Fleet-shaped bundles: rancher/, dex/, neuvector-crd/, neuvector/, neuvector-config/
scenarios/05-openeverest/                # Dex values, OpenEverest values, optional post-render
scenarios/06-shared-dex/                 # one Dex for three apps; Epinio's Dex chained to it
scenarios/07-google-workspace/           # Google connector with groups
tools/login-check.py                     # test a login end to end and print the ID token's claims
validation/                              # the offline checks behind each Validation section
```

## Validation

[`validation/validate.sh`](validation/validate.sh) renders every Helm chart with each scenario's values, builds each kustomization, packs each Fleet bundle, and runs the pinned Dex image in podman with each scenario's configuration under the same restrictions as the pod. A stand-in for Rancher (a Dex that enforces S256 PKCE and the client secret, and issues Rancher-style group names) lets the script drive complete logins through every scenario's Dex without a cluster. [`validation/README.md`](validation/README.md) explains how to run it and what each check proves.

Three paths also ran on a Harvester (RKE2) cluster managed by Rancher 2.15.3: the Rancher Apps install of scenario 01, through the catalog install action that Rancher's **Install** button calls; the Fleet delivery of scenario 02; and the Google connector of scenario 07, with throwaway credentials. No login against a real Rancher provider was run for this repository. The closest evidence is a production NeuVector login through the configuration of scenario 04, described there.

## Sources

- Dex documentation: https://dexidp.io/docs/
- Dex source, v2.46.1: https://github.com/dexidp/dex/tree/v2.46.1
- Rancher, Configure Rancher as an OIDC provider: https://documentation.suse.com/cloudnative/rancher-manager/v2.16/en/rancher-admin/users/authn-and-authz/configure-oidc-provider.html
- Rancher OIDC provider source, v2.16.0: https://github.com/rancher/rancher/tree/v2.16.0/pkg/oidc/provider
- Rancher feature flags source (`oidc-provider`), v2.16.0: https://github.com/rancher/rancher/blob/v2.16.0/pkg/features/feature.go
- External Secrets Operator: https://external-secrets.io
