<!--
owner: Krumware platform engineering
version: 0.1.0
last_updated: 2026-12-22
docs_standard: STD-010
docs_standard_version: 0.0.1
-->

# How to sign in through Dex with Google Workspace and its groups

This guide makes Google Workspace Dex's upstream identity provider, with group membership. Users sign in with their Workspace account, and Dex adds the Google groups they belong to as a `groups` claim. Apps map those groups to roles, as they map Rancher's groups in the other guides. Use it in place of Rancher as the upstream, or next to it as a second connector.

Google's ID token carries no groups. [Dex's Google connector](https://dexidp.io/docs/connectors/google/) reads them from the [Admin SDK Directory API](https://developers.google.com/workspace/admin/directory/reference/rest/v1/groups/list), as a service account that impersonates a Workspace user through domain-wide delegation. Most of this guide is that Google-side setup.

The file in this folder, [`dex-values.yaml`](../../manifests/google-workspace/dex-values.yaml), is the Dex chart configuration with the Google connector, the service account key mounted as a file, and the `login-check` test client.

The following diagram shows what Dex uses each Google credential for.

```mermaid
flowchart LR
    accTitle: Dex's two Google credentials
    accDescr: The browser signs in at Google with Dex's OAuth client, and Google returns an ID token with the user's email and hosted domain. Dex then uses the service account, impersonating a Workspace user through domain-wide delegation, to list the user's groups in the Admin SDK Directory API.
    user((User)) -- "sign in" --> google["accounts.google.com"]
    dex["Dex<br/>connector type google"] -- "OAuth client<br/>(client ID and secret)" --> google
    google -- "ID token: email, hd" --> dex
    dex -- "service account key,<br/>impersonating dex-groups@example.com,<br/>scope admin.directory.group.readonly" --> admin["Admin SDK Directory API<br/>groups.list"]
    admin -- "group emails" --> dex
```

*Figure 1. The OAuth client signs the user in; the service account reads the user's groups.*

Contents: [Prerequisites](#prerequisites) · [1. Create the OAuth client](#1-create-the-oauth-client) · [2. Create the service account and enable the Admin SDK](#2-create-the-service-account-and-enable-the-admin-sdk) · [3. Set up domain-wide delegation](#3-set-up-domain-wide-delegation) · [4. Choose the impersonated user](#4-choose-the-impersonated-user) · [5. Create the Secrets](#5-create-the-secrets) · [6. Install Dex](#6-install-dex) · [7. Verify the login](#7-verify-the-login) · [Group names in apps](#group-names-in-apps) · [Rollback](#rollback) · [Troubleshooting](#troubleshooting) · [Sources](#sources) · [Validation](#validation)

## Prerequisites

- A Google Workspace domain (`example.com` here) and a super administrator who can set up domain-wide delegation and assign admin roles.
- A Google Cloud project in that Workspace's organization, where you can create OAuth clients and service accounts, and change organization policy if service account keys are blocked (step 2).
- A downstream cluster with an ingress controller, a host name for Dex (`dex.example.com`), and its TLS Secret `dex-tls` in the namespace `dex`.

Run every command from the root of this repository.

## 1. Create the OAuth client

In the Google Cloud console, in your project:

1. Open **Google Auth Platform**, then **Branding** and configure the consent screen if the project has none. Under **Audience**, choose **Internal**, so that only accounts of your Workspace can sign in.
2. Open **Google Auth Platform**, then **Clients** and click **Create client**. Choose the application type **Web application**, and add `https://dex.example.com/callback` under **Authorized redirect URIs**.
3. Click **Create**, then copy the client ID and download the client secret. [Google stores client secrets hashed](https://support.google.com/cloud/answer/15549257) and shows one in full only when it is created. To replace a lost one, click **Add Secret** on the client, switch Dex to the new secret, then disable and delete the old one.

## 2. Create the service account and enable the Admin SDK

1. Open **APIs & Services**, then **Library**, search for **Admin SDK API**, and enable it.
2. In **IAM & Admin**, then **Service accounts**, create a service account, for example `dex-groups`. It needs no IAM roles, because the Google Admin console, not Cloud IAM, sets what it may read.
3. On the service account's **Details** page, copy its **Unique ID**, a number. The Google Admin console calls it the client ID.
4. Under **Keys**, choose **Add key**, then **Create new key**, then **JSON**. Keep the downloaded file until step 5, then delete it.

If key creation is refused, the organization policy `iam.managed.disableServiceAccountKeyCreation` is enforced; [Google enforces it by default](https://docs.cloud.google.com/organization-policy/restrict-service-accounts) on organizations created on or after 2024-05-03. An organization policy administrator can exempt this one project. Dex can also use Application Default Credentials instead of a key file, but only where a metadata server provides them, such as GKE or Compute Engine, which a Rancher-managed RKE2 cluster usually is not.

## 3. Set up domain-wide delegation

As a Workspace super administrator, in the Google Admin console:

1. Open **Security**, then **Access and data control**, then **API controls**, and click **Manage Domain Wide Delegation**.
2. Click **Add new**. Enter the service account's unique ID as the **Client ID**, and this one scope under **OAuth scopes**:

   ```text
   https://www.googleapis.com/auth/admin.directory.group.readonly
   ```

3. Click **Authorize**. [Google says](https://developers.google.com/workspace/admin/directory/v1/guides/delegation) the change can take up to 24 hours to apply.

Delegate that scope only. Domain-wide delegation lets the service account act as any user of the domain within the scopes you list, so this list is the service account's whole power.

## 4. Choose the impersonated user

The service account calls the Directory API as a Workspace user. Choose one whose admin role allows reading groups, for example a dedicated user `dex-groups@example.com` with the [**Groups Reader**](https://knowledge.workspace.google.com/admin/users/prebuilt-administrator-roles) admin role (**Account**, then **Admin roles** in the Google Admin console), rather than a super administrator. Dex's configuration names that user per domain:

```yaml
domainToAdminEmail:
  example.com: dex-groups@example.com
```

`domainToAdminEmail` replaces the deprecated `adminEmail` ([`google.go`](https://github.com/dexidp/dex/blob/v2.46.1/connector/google/google.go)), which Dex still accepts as the entry for `*`, any domain.

## 5. Create the Secrets

Create the two Secrets from the files you downloaded, then delete the files:

```sh
kubectl --context downstream create namespace dex
kubectl --context downstream label namespace dex \
  pod-security.kubernetes.io/enforce=restricted pod-security.kubernetes.io/warn=restricted

kubectl --context downstream -n dex create secret generic dex-google-oauth \
  --from-literal=GOOGLE_CLIENT_ID=<client ID>.apps.googleusercontent.com \
  --from-file=GOOGLE_CLIENT_SECRET=<file with the client secret>
kubectl --context downstream -n dex create secret generic dex-google-service-account \
  --from-file=service-account.json=<downloaded key file>

shred -u <file with the client secret> <downloaded key file>
```

With External Secrets, store both in your secret store and build the same two Secrets with `ExternalSecret`s; the key file can live in one property and be written out with `secretKey: service-account.json`.

## 6. Install Dex

The connector in [`dex-values.yaml`](../../manifests/google-workspace/dex-values.yaml):

```yaml
connectors:
  - type: google
    id: google
    name: Google
    config:
      clientID: $GOOGLE_CLIENT_ID
      clientSecret: $GOOGLE_CLIENT_SECRET
      redirectURI: https://dex.example.com/callback
      hostedDomains:
        - example.com
      serviceAccountFilePath: /etc/dex-google/service-account.json
      domainToAdminEmail:
        example.com: dex-groups@example.com
      fetchTransitiveGroupMembership: true
```

- `hostedDomains` admits only accounts whose `hd` claim is listed, and sends the first domain to Google as a hint. With an **Internal** consent screen Google already refuses outside accounts; the check in Dex keeps that true if the consent screen changes.
- `serviceAccountFilePath` points at the key, which the values mount read-only from `dex-google-service-account` at `/etc/dex-google`. The chart mounts its own configuration at `/etc/dex`, so the key lives elsewhere. `podSecurityContext.fsGroup: 1001` gives Dex's group read access to the file (mode `0440`) while the pod stays `restricted`.
- `fetchTransitiveGroupMembership: true` also returns the groups that contain the user's groups.
- An optional `groups` list admits only members of those groups.

Install Dex:

```sh
helm upgrade --install dex dex --repo https://charts.dexidp.io --version 0.26.0 \
  --kube-context downstream -n dex -f manifests/google-workspace/dex-values.yaml
```

To keep Rancher as a second way in, add the `rancher` connector from [the Rancher upstream guide](authenticate-apps-with-rancher-through-dex.md) to `connectors` and its Secret to `envFrom`. Dex then shows a page to choose between Google and Rancher, unless an app passes `connector_id`, and the two connectors' group names differ in form.

## 7. Verify the login

1. Dex started with the connector. A running pod shows that the key file was readable and `domainToAdminEmail` was set, because Dex exits when its only connector fails to open.

   ```sh
   kubectl --context downstream -n dex rollout status deploy/dex
   kubectl --context downstream -n dex logs deploy/dex | grep -i connector
   ```

2. The `login-check` client returns your groups. On a machine with a browser:

   ```sh
   python3 tools/login-check.py --issuer https://dex.example.com --connector google \
     --scope "openid profile email groups"
   ```

   Open the URL it prints and sign in with your Workspace account. The claims include `email`, and `groups` lists your groups' email addresses.

## Group names in apps

Google groups reach apps as group email addresses, for example `platform-admins@example.com`. Use those strings where the other guides use Rancher's `github_team://...` principals: in NeuVector's `group_mapped_roles` ([the NeuVector guide](sign-in-to-neuvector-with-rancher-through-dex.md#6-map-groups-to-roles)), OpenEverest's `policy.csv` ([the OpenEverest guide](sign-in-to-openeverest-with-rancher-through-dex.md#3-configure-openeverest)), and Epinio's `dex.rolesMapping` ([the shared Dex guide](share-one-dex-between-neuvector-openeverest-and-epinio.md#5-connect-epinio)).

## Rollback

Uninstall Dex and delete its Secrets. In Google, delete the service account's key, remove the domain-wide delegation entry, and delete the OAuth client.

## Troubleshooting

| Symptom | Cause | Fix |
| --- | --- | --- |
| Dex restarts; its log shows `directory service requires the domainToAdminEmail option to be configured` | `serviceAccountFilePath` is set and `domainToAdminEmail` is not. | Add it (step 4). |
| Dex restarts; its log shows `error reading credentials from file` | The Secret is missing, or the file is not readable by UID 1001. | Check the Secret and the `fsGroup` in the values. |
| Login fails with `google: could not retrieve groups` and `unauthorized_client` | Domain-wide delegation is missing, uses the wrong client ID, or has not propagated yet. | Step 3; allow up to 24 hours. |
| Login fails with `google: could not retrieve groups` and `Not Authorized to access this resource/api` | The impersonated user cannot read groups. | Give it the Groups Reader role (step 4). |
| Login fails with `oidc: unexpected hd claim` | The account belongs to a domain outside `hostedDomains`. | Sign in with a Workspace account, or add the domain. |
| Login fails with `is not in any of the required groups` | The `groups` filter is set and the user is in none of the groups. | Add the user, or widen the filter. |

Errors that Dex or Rancher's provider reports in any guide are listed under Known errors in the [Dex](../reference/dex.md#known-errors) and [Rancher OIDC provider](../reference/rancher-oidc-provider.md#known-errors) references.

## Sources

- Dex Google connector: https://dexidp.io/docs/connectors/google/
- Dex Google connector source, v2.46.1: https://github.com/dexidp/dex/blob/v2.46.1/connector/google/google.go
- Google Workspace, perform domain-wide delegation of authority: https://developers.google.com/workspace/admin/directory/v1/guides/delegation
- Admin SDK Directory API, groups.list: https://developers.google.com/workspace/admin/directory/reference/rest/v1/groups/list
- Google Cloud, Manage OAuth clients (secrets shown once, rotation): https://support.google.com/cloud/answer/15549257
- Google Cloud, Restrict service account usage (`iam.managed.disableServiceAccountKeyCreation`): https://docs.cloud.google.com/organization-policy/restrict-service-accounts
- Google Workspace, pre-built administrator roles (Groups Reader): https://knowledge.workspace.google.com/admin/users/prebuilt-administrator-roles

For every setting, see the [Dex reference](../reference/dex.md) and the [Rancher OIDC provider reference](../reference/rancher-oidc-provider.md).

## Validation

Run on 2026-12-22:

- `helm template` renders [`dex-values.yaml`](../../manifests/google-workspace/dex-values.yaml) with a `restricted` pod security context and the key mounted read-only ([`validation/validate.sh`](../../validation/validate.sh)).
- In podman, with a throwaway service account key and fake OAuth credentials: Dex starts with the Google connector opened, connector failures and unknown configuration keys being fatal, and `/auth` with `connector_id=google` redirects to `accounts.google.com` with `hd=example.com`.
- On a Harvester (RKE2) cluster, in a namespace enforcing `restricted`, the chart installed with these values and throwaway credentials, and Dex started with the Google connector opened. That shows the pod, running as UID 1001 with `fsGroup` 1001, read the key from its Secret.

Not run: a login with a real Workspace account, and the Directory API call that reads groups; this repository had no Workspace domain to test against.
