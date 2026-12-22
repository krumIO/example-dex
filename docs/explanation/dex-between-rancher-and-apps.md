<!--
owner: Krumware platform engineering
version: 0.1.0
last_updated: 2026-12-22
docs_standard: STD-010
docs_standard_version: 0.0.1
-->

# Dex between Rancher and apps

Why do some apps need Dex before their users can sign in with Rancher, and what does Dex do for them? This page supports [How to authenticate apps with Rancher through Dex](../how-to/authenticate-apps-with-rancher-through-dex.md).

Contents: [Rancher's requirements](#ranchers-requirements) · [Apps that need Dex](#apps-that-need-dex) · [Login path](#login-path) · [Comparison](#comparison) · [Sources](#sources) · [Related pages](#related-pages)

## Rancher's requirements

Rancher 2.12 and later can act as an [OIDC provider](https://documentation.suse.com/cloudnative/rancher-manager/v2.16/en/rancher-admin/users/authn-and-authz/configure-oidc-provider.html) for other apps. Each app is registered as an `OIDCClient` resource, and users sign in with the same account they use for Rancher, whatever Rancher authenticates against (GitHub, Active Directory, Keycloak and others). Rancher's provider is strict in four ways, all visible in [its source](https://github.com/rancher/rancher/tree/v2.16.0/pkg/oidc/provider):

- Authorization codes go only to requests that carry a PKCE challenge with the method `S256`. A request without one is sent back with `invalid_request`.
- The token endpoint requires the client secret, PKCE or not, so every client is confidential and none is public.
- A `groups` claim appears only for a client whose `OIDCClient` lists `groups` in `spec.scopes` (Rancher 2.14 and later), and the discovery document does not advertise that scope.
- No usable CORS headers come back, so a browser cannot read the provider's endpoints from another origin.

## Apps that need Dex

An app whose OIDC client sends an S256 challenge and keeps a client secret can sign in at Rancher directly and does not need Dex. Two kinds of app fail. NeuVector 5.7.0's OIDC client sends no PKCE challenge, so Rancher refuses the login at the first step. OpenEverest's UI is a browser app with no client secret, so Rancher refuses it at the token exchange. Dex fixes both by sitting in the middle. Toward Rancher it is a confidential client that uses PKCE, and toward each app it offers the kind of client that app supports.

## Login path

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

## Comparison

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

The same arrangement works with Google Workspace in place of Rancher, as in [How to sign in through Dex with Google Workspace and its groups](../how-to/sign-in-through-dex-with-google-workspace-and-its-groups.md).

## Sources

- Rancher, Configure Rancher as an OIDC provider: https://documentation.suse.com/cloudnative/rancher-manager/v2.16/en/rancher-admin/users/authn-and-authz/configure-oidc-provider.html
- Rancher OIDC provider source, v2.16.0: https://github.com/rancher/rancher/tree/v2.16.0/pkg/oidc/provider

## Related pages

- [How to authenticate apps with Rancher through Dex](../how-to/authenticate-apps-with-rancher-through-dex.md)
- [Shared and per-app Dex](shared-and-per-app-dex.md)
- [Rancher OIDC provider](../reference/rancher-oidc-provider.md)
- [Dex](../reference/dex.md)
