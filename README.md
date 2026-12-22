# example-dex

This repository runs [Dex](https://dexidp.io), an OpenID Connect (OIDC) provider, in Rancher-managed Kubernetes clusters. Dex stands between an identity provider (Rancher, or Google Workspace) and apps that need a login: NeuVector, OpenEverest and Epinio.

> **Status:** example configurations, not a supported product.
>
> - **Validated on 2026-12-22:** the manifests, and logins against a stand-in for Rancher, offline with Dex 2.46.1, and [the Rancher Apps guide](docs/how-to/deploy-dex-from-rancher-apps.md#validation) on Rancher 2.16.0, including a complete login.
> - **Not exercised:** the OpenEverest and Epinio servers, a Google Workspace login, and the secret-store bundles of the Fleet guide.
>
> The Validation section of each guide says exactly what ran.

## How it works

Dex has no users of its own. It signs people in through another identity provider, with a plugin it calls a [connector](https://dexidp.io/docs/connectors/), and issues its own tokens to the apps registered with it.

Rancher 2.12 and later is an [OIDC provider](https://documentation.suse.com/cloudnative/rancher-manager/v2.16/en/rancher-admin/users/authn-and-authz/configure-oidc-provider.html) too, but it accepts only clients that send a PKCE challenge and keep a client secret. NeuVector sends no challenge, and OpenEverest's browser UI has no secret. Dex meets both demands toward Rancher and offers each app the kind of client it supports. [Dex between Rancher and apps](docs/explanation/dex-between-rancher-and-apps.md) has the details and a diagram.

The setups use Helm values, plain manifests, Rancher Apps and Fleet. All of them keep secrets out of Git, pin chart and image versions, and run Dex under the [Pod Security Standard](https://kubernetes.io/docs/concepts/security/pod-security-standards/) `restricted`.

## Prerequisites

- Rancher 2.14 or later, with the `oidc-provider` feature flag active (**Global Settings**, then **Feature Flags**).
- kubectl access to Rancher's management cluster and to the cluster that runs Dex.
- A DNS name for Dex, with a certificate that browsers and the apps trust.

The tutorial needs none of these, only podman and a browser. Each guide lists what else it needs.

## Installation

Follow [How to deploy Dex from Rancher Apps](docs/how-to/deploy-dex-from-rancher-apps.md) for one cluster, or [How to deploy Dex with Fleet](docs/how-to/deploy-dex-with-fleet.md) for several. Replace the [placeholders](docs/reference/placeholders.md) first.

## Documentation

### Tutorials

Start here if Dex is new to you.

- [A first login through Dex](docs/tutorials/a-first-login-through-dex.md): run Dex on your own machine and read the token it issues, in about 10 minutes.

### How-to guides

For operators who know which setup they want.

Install Dex:

- [How to deploy Dex from Rancher Apps](docs/how-to/deploy-dex-from-rancher-apps.md): install Dex through Rancher's **Apps** pages, step by step with screenshots.
- [How to deploy Dex with Fleet](docs/how-to/deploy-dex-with-fleet.md): deliver the same Dex to many clusters with Fleet, its secret through External Secrets.

Connect apps to Rancher:

- [How to authenticate apps with Rancher through Dex](docs/how-to/authenticate-apps-with-rancher-through-dex.md): connect Dex to Rancher and register confidential and browser apps. The other Rancher guides build on it.
- [How to sign in to NeuVector with Rancher through Dex](docs/how-to/sign-in-to-neuvector-with-rancher-through-dex.md): NeuVector's **Login with OpenID**, with Rancher groups mapped to roles.
- [How to sign in to OpenEverest with Rancher through Dex](docs/how-to/sign-in-to-openeverest-with-rancher-through-dex.md): OpenEverest's browser login, with RBAC by Rancher group.
- [How to share one Dex between NeuVector, OpenEverest and Epinio](docs/how-to/share-one-dex-between-neuvector-openeverest-and-epinio.md): one Dex and one Rancher client for three apps.

Use another identity provider:

- [How to sign in through Dex with Google Workspace and its groups](docs/how-to/sign-in-through-dex-with-google-workspace-and-its-groups.md): Google Workspace as the upstream, with group membership.

Check the repository:

- [How to run the validation](docs/how-to/run-the-validation.md): check every manifest and login without a cluster.

### Explanation

For readers deciding how to use Dex.

- [Dex between Rancher and apps](docs/explanation/dex-between-rancher-and-apps.md): what Rancher's provider demands, and which apps cannot meet it.
- [Shared and per-app Dex](docs/explanation/shared-and-per-app-dex.md): where a failure or a change lands in each layout.
- [Offline validation without a cluster](docs/explanation/offline-validation-without-a-cluster.md): how the stand-in for Rancher works, and what it leaves out.

### Reference

For readers who need an exact value or behavior.

- [Rancher OIDC provider](docs/reference/rancher-oidc-provider.md): endpoints, scopes, claims and errors of Rancher's provider.
- [Dex](docs/reference/dex.md): the settings, defaults and errors of Dex and its connectors.
- [NeuVector](docs/reference/neuvector.md): what NeuVector's OpenID login sends and expects.
- [OpenEverest](docs/reference/openeverest.md): what OpenEverest's login sends and expects.
- [Epinio](docs/reference/epinio.md): how Epinio's own Dex is configured.
- [Pinned versions](docs/reference/pinned-versions.md): every chart, image and API version, with its source.
- [Placeholders](docs/reference/placeholders.md): the names to replace in the manifests.
- [validate.sh](docs/reference/validate-sh.md): what each check in `validation/validate.sh` proves.
- [login-check.py](docs/reference/login-check-py.md): the options of `tools/login-check.py`.
- [Repository layout](docs/reference/repository-layout.md): the repository tree, and the documentation for each component.
