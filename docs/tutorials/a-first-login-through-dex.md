<!--
owner: Krumware platform engineering
version: 0.1.0
last_updated: 2026-12-22
docs_standard: STD-010
docs_standard_version: 0.0.1
-->

# A first login through Dex

In this tutorial we will run Dex on our own machine, sign in through it, and read the token it issues. About 10 minutes.

A second Dex plays the part of Rancher, so we need no cluster and no Rancher server. It is as strict as Rancher: it refuses a login without PKCE.

## Prerequisites

We need:

- Linux with [podman](https://podman.io/docs/installation), `openssl`, `curl` and `python3`.
- A browser on the same machine.
- Ports 5556, 5558, 5560, 5561 and 8000 free on `127.0.0.1`.

Run every command from the root of this repository.

## 1. Create the shared secret

Dex signs in at its upstream with a client ID and a secret. We generate the secret into a file that both containers read:

```sh
(umask 077; cat > first-login.env <<EOF
RANCHER_OIDC_CLIENT_ID=first-login
RANCHER_OIDC_CLIENT_SECRET=$(openssl rand -hex 24)
NO_PKCE_APP_SECRET=$(openssl rand -hex 24)
EOF
)
cut -d= -f1 first-login.env
```

We see the three names, without their values:

```text
RANCHER_OIDC_CLIENT_ID
RANCHER_OIDC_CLIENT_SECRET
NO_PKCE_APP_SECRET
```

## 2. Start the stand-in for Rancher

```sh
podman run -d --name first-login-rancher --network host --env-file first-login.env \
  -v "$PWD/validation/fake-rancher.yaml:/etc/dex/config.yaml:ro" \
  ghcr.io/dexidp/dex:v2.46.1-distroless dex serve /etc/dex/config.yaml \
  --web-http-addr 127.0.0.1:5560 --telemetry-addr 127.0.0.1:5561
sleep 3
curl -s http://127.0.0.1:5560/oidc/.well-known/openid-configuration | grep '"issuer"'
```

The last command prints the stand-in's issuer:

```text
  "issuer": "http://127.0.0.1:5560/oidc",
```

## 3. Start Dex

[`manifests/first-login/dex.yaml`](../../manifests/first-login/dex.yaml) points Dex at the stand-in and registers one client, `login-check`.

```sh
podman run -d --name first-login-dex --network host --env-file first-login.env \
  -v "$PWD/manifests/first-login/dex.yaml:/etc/dex/config.yaml:ro" \
  ghcr.io/dexidp/dex:v2.46.1-distroless dex serve /etc/dex/config.yaml \
  --web-http-addr 127.0.0.1:5556 --telemetry-addr 127.0.0.1:5558
sleep 3
curl -s http://127.0.0.1:5556/.well-known/openid-configuration | grep '"issuer"'
```

This time the issuer is our Dex:

```text
  "issuer": "http://127.0.0.1:5556",
```

## 4. Sign in

```sh
python3 tools/login-check.py --issuer http://127.0.0.1:5556
```

The script prints a URL and waits. Open the URL in the browser. The address bar changes from port 5556 to port 5560: Dex has sent us on to the stand-in. Sign in as `admin@example.com` with the password `password`.

The browser shows `Login finished. Return to the terminal.`, and the terminal prints the token's claims. Among them:

```text
  "aud": "login-check",
  "groups": [
    "github_team://TEAM_ID",
    "github_org://ORG_ID"
  ],
  "iss": "http://127.0.0.1:5556",
  "name": "Example Admin",
```

Notice `iss`. We typed the password at the stand-in, but the token comes from Dex, and the groups came along unchanged.

## 5. Cleanup

```sh
podman rm -f first-login-dex first-login-rancher
rm first-login.env
```

Podman prints a line for each of the two containers it removed.

## Results

- We ran Dex between a client and an identity provider that demands PKCE and a client secret.
- We signed in at the provider, and received a token issued by Dex.
- We saw the provider's groups in Dex's token, which is what apps map to roles.

## Next steps

- [How to deploy Dex from Rancher Apps](../how-to/deploy-dex-from-rancher-apps.md): the same Dex on a cluster, with a real Rancher.
- [Dex between Rancher and apps](../explanation/dex-between-rancher-and-apps.md): why the detour through Dex is needed.
- [Dex](../reference/dex.md): every setting used here.

## Validation

Run on 2026-12-22 on Linux (WSL 2) with podman: every command block as printed here, with the login in a headless Chromium. The outputs matched the ones shown.
