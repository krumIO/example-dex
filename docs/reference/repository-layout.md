<!--
owner: Krumware platform engineering
version: 0.1.0
last_updated: 2026-12-22
docs_standard: STD-010
docs_standard_version: 0.0.1
-->

# Repository layout

`docs/` holds the documentation, one folder per Diátaxis category. `manifests/`, `tools/` and `validation/` hold the files it uses. New to the repository? Start with [A first login through Dex](../tutorials/a-first-login-through-dex.md).

## Tree

```text
README.md                Landing page and documentation map
docs/
  tutorials/             One guided path to a working login
  how-to/                Task guides
  explanation/           Design background
  reference/             Facts about each component
manifests/
  first-login/           The tutorial's Dex configuration
  rancher-apps/          Rancher Apps: ClusterRepo, Namespace, OIDCClient, values
  fleet/                 Fleet bundles dex/, secrets/ and rancher/, and the GitRepos
  rancher-upstream/      Dex with confidential and public clients; optional Rancher CORS route
  neuvector/             Fleet bundles for NeuVector and its Dex
  openeverest/           Dex and OpenEverest values, optional post-render
  shared-dex/            One Dex for three apps; Epinio's Dex chained to it
  google-workspace/      Google connector with groups
tools/                   login-check.py
validation/              Offline checks
```

## Documentation by component

| Component | Tutorial | How-to | Explanation | Reference |
| --- | --- | --- | --- | --- |
| Dex | [First login](../tutorials/a-first-login-through-dex.md) | [Rancher Apps](../how-to/deploy-dex-from-rancher-apps.md), [Fleet](../how-to/deploy-dex-with-fleet.md), [Google Workspace](../how-to/sign-in-through-dex-with-google-workspace-and-its-groups.md) | [Shared and per-app Dex](../explanation/shared-and-per-app-dex.md) | [Dex](dex.md) |
| Rancher's provider | | [Rancher upstream](../how-to/authenticate-apps-with-rancher-through-dex.md) | [Dex between Rancher and apps](../explanation/dex-between-rancher-and-apps.md) | [Rancher OIDC provider](rancher-oidc-provider.md) |
| NeuVector | | [Sign in to NeuVector](../how-to/sign-in-to-neuvector-with-rancher-through-dex.md) | [Dex between Rancher and apps](../explanation/dex-between-rancher-and-apps.md) | [NeuVector](neuvector.md) |
| OpenEverest | | [Sign in to OpenEverest](../how-to/sign-in-to-openeverest-with-rancher-through-dex.md) | [Dex between Rancher and apps](../explanation/dex-between-rancher-and-apps.md) | [OpenEverest](openeverest.md) |
| Epinio | | [Share one Dex](../how-to/share-one-dex-between-neuvector-openeverest-and-epinio.md) | [Shared and per-app Dex](../explanation/shared-and-per-app-dex.md) | [Epinio](epinio.md) |
| Validation | | [Run the validation](../how-to/run-the-validation.md) | [Offline validation](../explanation/offline-validation-without-a-cluster.md) | [validate.sh](validate-sh.md), [login-check.py](login-check-py.md) |
