<!--
owner: Krumware platform engineering
version: 0.1.0
last_updated: 2026-12-22
docs_standard: STD-010
docs_standard_version: 0.0.1
-->

# login-check.py

`tools/login-check.py` signs in through a Dex issuer as a public PKCE client and prints the claims of the ID token. [A first login through Dex](../tutorials/a-first-login-through-dex.md) uses it, as do the verification steps of the [how-to guides](../how-to/README.md).

## Files

| Path | Content |
| --- | --- |
| [`tools/login-check.py`](../../tools/login-check.py) | The script; Python standard library only |

## Values

| Value | Type | Default | Description |
| --- | --- | --- | --- |
| `--issuer` | URL | none, required | Dex's issuer |
| `--client-id` | string | `login-check` | The static client to sign in as |
| `--scope` | string | `openid profile groups` | Scopes to request, separated by spaces |
| `--connector` | string | none | Dex connector ID, to skip Dex's connector list |

## Constraints

- The client must be registered in Dex as public, with the redirect URI `http://127.0.0.1:8000/callback`.
- The browser must run on the same machine, with port 8000 free.
- The script does not verify the token's signature.
