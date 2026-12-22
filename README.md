# example-dex

[Dex](https://dexidp.io) is an OpenID Connect (OIDC) provider with no users of its own. It signs people in through another identity provider, using a plugin that Dex calls a [connector](https://dexidp.io/docs/connectors/), and issues its own tokens to the apps registered with it. This repository runs Dex in Rancher-managed Kubernetes clusters and places it between an identity provider (Rancher, or Google Workspace) and apps that need a login: NeuVector, OpenEverest and Epinio.

The repository is Kubernetes-focused, with Helm values, plain manifests, Rancher Apps and Fleet. Every scenario keeps secrets out of Git, pins its chart and image versions, and runs Dex under the [Pod Security Standard](https://kubernetes.io/docs/concepts/security/pod-security-standards/) `restricted`.

> Written for Dex v2.46.1 (Helm chart 0.26.0), Rancher 2.15 and 2.16, NeuVector 5.7.0, OpenEverest 1.18.0 and Epinio 1.14.5, the current releases on 2026-12-22. [`docs/reference.md`](docs/reference.md) lists every pinned version, the prerequisites the scenarios share, the placeholders and the source behind each claim. Each scenario ends with a Validation section that states what was run and what was not.

Contents: [Dex between Rancher and apps](#dex-between-rancher-and-apps) · [Scenarios](#scenarios) · [One Dex or several](#one-dex-or-several) · [Validation](#validation) · [Sources](#sources)

## Dex between Rancher and apps

Rancher 2.12 and later can act as an [OIDC provider](https://documentation.suse.com/cloudnative/rancher-manager/v2.16/en/rancher-admin/users/authn-and-authz/configure-oidc-provider.html) for other apps. Each app is registered as an `OIDCClient` resource, and users sign in with the same account they use for Rancher, whatever Rancher authenticates against (GitHub, Active Directory, Keycloak and others). Rancher's provider is strict in four ways, all visible in [its source](https://github.com/rancher/rancher/tree/v2.16.0/pkg/oidc/provider):

- Authorization codes go only to requests that carry a PKCE challenge with the method `S256`. A request without one is sent back with `invalid_request`.
- The token endpoint requires the client secret, PKCE or not, so every client is confidential and none is public.
- A `groups` claim appears only for a client whose `OIDCClient` lists `groups` in `spec.scopes` (Rancher 2.14 and later), and the discovery document does not advertise that scope.
- No usable CORS headers come back, so a browser cannot read the provider's endpoints from another origin.

An app whose OIDC client sends an S256 challenge and keeps a client secret can sign in at Rancher directly and does not need Dex. Two kinds of app fail. NeuVector 5.7.0's OIDC client sends no PKCE challenge, so Rancher refuses the login at the first step. OpenEverest's UI is a browser app with no client secret, so Rancher refuses it at the token exchange. Dex fixes both by sitting in the middle. Toward Rancher it is a confidential client that uses PKCE, and toward each app it offers the kind of client that app supports.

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

*Figure 1. Dex holds Rancher's client secret and performs PKCE toward Rancher; the app only ever talks to Dex.*

Each app uses one of the two kinds of client Dex offers, whichever its code supports. They differ in where the code exchange happens:

| Property | Confidential client | Public client |
| --- | --- | --- |
| Location | A server | The browser, or a user's machine |
| Client secret | Yes | No |
| PKCE from the app | Optional | Required |
| Code exchange | The app's server, at Dex's token endpoint | The browser or CLI, at Dex's token endpoint |
| CORS on Dex | Not needed | Needed for browser apps |
| Examples | NeuVector, Grafana, oauth2-proxy | OpenEverest's UI, single-page apps, CLIs |
| Dex configuration | `secretEnv` (or `secret`) | `public: true` |

Toward Rancher, Dex is always the confidential client and always uses PKCE, which is what lets both kinds of app work with a provider that demands both.

The same arrangement works with Google Workspace in place of Rancher ([scenario 07](scenarios/07-google-workspace)), and one Dex can serve several apps ([scenario 06](scenarios/06-shared-dex)).

## Scenarios

| Scenario | Coverage |
| --- | --- |
| [01-deploy-from-rancher-apps](scenarios/01-deploy-from-rancher-apps) | Install Dex through Rancher's **Apps** pages: the chart repository, a restricted namespace, the Secret, and the values editor. |
| [02-deploy-with-fleet](scenarios/02-deploy-with-fleet) | The same Dex through Fleet: `fleet.yaml`, External Secrets for the client secret, `dependsOn`, and the management-cluster bundle for the `OIDCClient`. |
| [03-rancher-upstream-with-pkce](scenarios/03-rancher-upstream-with-pkce) | The configuration the first two install, explained: Rancher as Dex's upstream, `pkceChallenge`, the `groups` scope, CORS, and confidential versus public clients. |
| [04-neuvector](scenarios/04-neuvector) | NeuVector's "Login with OpenID" through a Dex of its own, next to Rancher's single sign-on link, with group-to-role mapping and the issuer-reachability pattern. |
| [05-openeverest](scenarios/05-openeverest) | OpenEverest's UI, a public PKCE client, through Dex, with group-based RBAC. |
| [06-shared-dex](scenarios/06-shared-dex) | One Dex for NeuVector, OpenEverest and Epinio. |
| [07-google-workspace](scenarios/07-google-workspace) | Google Workspace as the upstream provider, with group membership read from the Admin SDK. |

[Scenario 03](scenarios/03-rancher-upstream-with-pkce) explains what each value does, and scenarios [01](scenarios/01-deploy-from-rancher-apps) and [02](scenarios/02-deploy-with-fleet) install the same [values file](scenarios/01-deploy-from-rancher-apps/values.yaml) in two ways. Scenarios [04](scenarios/04-neuvector) to [07](scenarios/07-google-workspace) each stand alone and link back for the shared steps. The prerequisites they share, the placeholders in the manifests and the repository layout are in [`docs/reference.md`](docs/reference.md#common-prerequisites).

## One Dex or several

Scenarios [04](scenarios/04-neuvector) and [05](scenarios/05-openeverest) give each app a Dex of its own, and [scenario 06](scenarios/06-shared-dex) shares one Dex between three apps. The difference is where a failure or a change lands.

| Aspect | One shared Dex | One Dex per app |
| --- | --- | --- |
| Rancher `OIDCClient` resources and secrets to rotate | One | One per app |
| Upstream change (for example Google instead of Rancher) | One configuration | Every Dex |
| Effect of a Dex outage or a bad change | Every app's login stops | One app's login stops |
| Restarts | Each client change restarts the shared Dex, for all apps | Each Dex restarts alone |
| Storage and RBAC | `kubernetes` storage for two replicas: CRDs and a ClusterRole | `memory`, one replica, no Kubernetes API access |
| Configuration owner | One values file that several app teams change | Each app's team |

Users get single sign-on across apps either way, from their Rancher session: Dex keeps no browser session of its own by default ([`set.go`](https://github.com/dexidp/dex/blob/v2.46.1/pkg/featureflags/set.go)), so it sends each login to Rancher, which recognizes the signed-in user. A shared Dex means one `OIDCClient` and one secret to rotate, but one Dex outage stops logins to every app. It fits a cluster run by one platform team. A Dex per app fits apps run by different teams, or an app that must keep working while another app's Dex is changed.

Epinio's own Dex is a poor shared Dex. Its chart writes `web.allowedOrigins` from the Rancher URL only and refuses a `web` key in `dex.extraConfig` ([`templates/dex.yaml`](https://github.com/epinio/helm-charts/blob/main/chart/epinio/templates/dex.yaml)), so browser apps such as OpenEverest cannot get CORS headers from it. Confidential clients such as NeuVector could use it through `dex.extraStaticClients`, but every change then goes through Epinio's chart and restarts Epinio's logins.

## Validation

Every scenario was checked without a cluster with [`validation/validate.sh`](validation/validate.sh), which [`validation/README.md`](validation/README.md) explains how to run. It renders every Helm chart with each scenario's values, builds each kustomization, packs each Fleet bundle, and runs the pinned Dex image in podman with each scenario's configuration, under the same restrictions as the pod. [`docs/reference.md`](docs/reference.md#validation-checks) lists what each check proves.

Rancher cannot run on a workstation, so the script stands a second Dex in for Rancher's provider ([`validation/fake-rancher.yaml`](validation/fake-rancher.yaml)). Like Rancher, the stand-in refuses an authorization request without an S256 challenge, requires the client secret at its token endpoint, and returns groups in Rancher's principal format only when the `groups` scope is requested. That makes complete logins through each scenario's Dex possible without a cluster. The stand-in differs from Rancher in four ways:

- The authorization endpoint is `/oidc/auth`, not `/oidc/authorize`.
- Error messages are Dex's, such as `PKCE is required`, not Rancher's.
- `OIDCClient.spec.scopes` is not modeled.
- An `email` claim is issued when asked, which Rancher never does.

The offline checks do not exercise ingress, certificates, DNS, Pod Security admission, Rancher's real provider, the apps' servers or Google. Three paths therefore also ran on a Harvester (RKE2) cluster managed by Rancher 2.15.3:

- the Rancher Apps install of [scenario 01](scenarios/01-deploy-from-rancher-apps), through the catalog install action that Rancher's **Install** button calls;
- the Fleet delivery of [scenario 02](scenarios/02-deploy-with-fleet);
- the Google connector of [scenario 07](scenarios/07-google-workspace), with throwaway credentials.

No login against a real Rancher provider was run for this repository. The closest evidence is a production NeuVector login through the configuration of [scenario 04](scenarios/04-neuvector#validation), described there.

## Sources

- Dex connectors: https://dexidp.io/docs/connectors/
- Dex feature flags, v2.46.1: https://github.com/dexidp/dex/blob/v2.46.1/pkg/featureflags/set.go
- Kubernetes Pod Security Standards: https://kubernetes.io/docs/concepts/security/pod-security-standards/
- Rancher, Configure Rancher as an OIDC provider: https://documentation.suse.com/cloudnative/rancher-manager/v2.16/en/rancher-admin/users/authn-and-authz/configure-oidc-provider.html
- Rancher OIDC provider source, v2.16.0: https://github.com/rancher/rancher/tree/v2.16.0/pkg/oidc/provider
- Epinio Helm chart, `templates/dex.yaml`: https://github.com/epinio/helm-charts/blob/main/chart/epinio/templates/dex.yaml
