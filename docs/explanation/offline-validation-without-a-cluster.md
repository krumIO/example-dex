<!--
owner: Krumware platform engineering
version: 0.1.0
last_updated: 2026-12-22
docs_standard: STD-010
docs_standard_version: 0.0.1
-->

# Offline validation without a cluster

How can a login through Rancher be tested without a Rancher server, and what does such a test leave out? This page supports [How to run the validation](../how-to/run-the-validation.md).

## The stand-in for Rancher

Rancher cannot run on a workstation, so the script stands a second Dex in for Rancher's provider ([`validation/fake-rancher.yaml`](../../validation/fake-rancher.yaml)). Like Rancher, the stand-in refuses an authorization request without an S256 challenge, requires the client secret at its token endpoint, and returns groups in Rancher's principal format only when the `groups` scope is requested. That makes complete logins through each Dex possible without a cluster. The stand-in differs from Rancher in four ways:

- The authorization endpoint is `/oidc/auth`, not `/oidc/authorize`.
- Error messages are Dex's, such as `PKCE is required`, not Rancher's.
- `OIDCClient.spec.scopes` is not modeled.
- An `email` claim is issued when asked, which Rancher never does.

## Paths outside the offline checks

The offline checks do not exercise ingress, certificates, DNS, Pod Security admission, Rancher's real provider, the apps' servers or Google. The Validation section at the end of each how-to guide states which of those paths also ran on a cluster, and which did not run at all.

## Related pages

- [How to run the validation](../how-to/run-the-validation.md)
- [validate.sh](../reference/validate-sh.md)
