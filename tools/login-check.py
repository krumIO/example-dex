#!/usr/bin/env python3
"""Sign in through a Dex issuer and print the claims of the ID token it returns.

The script is a public OIDC client that uses PKCE (S256), the same flow a browser
app uses. It prints a login URL, waits for the redirect on
http://127.0.0.1:8000/callback, exchanges the code at the issuer's token
endpoint, and prints the ID token's claims. It verifies nothing cryptographically:
it shows what the issuer put in the token.

Register the client in Dex first (the values files call it `login-check`):

    staticClients:
      - id: login-check
        name: Login check
        public: true
        redirectURIs:
          - http://127.0.0.1:8000/callback

Usage:

    python3 tools/login-check.py --issuer https://dex.example.com
    python3 tools/login-check.py --issuer https://dex.example.com --scope "openid profile groups"

Standard library only. The token is never written to disk.
"""

import argparse
import base64
import hashlib
import http.server
import json
import secrets
import sys
import urllib.parse
import urllib.request

REDIRECT_HOST = "127.0.0.1"
REDIRECT_PORT = 8000
REDIRECT_URI = f"http://{REDIRECT_HOST}:{REDIRECT_PORT}/callback"


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def pkce_pair() -> tuple[str, str]:
    verifier = b64url(secrets.token_bytes(32))
    challenge = b64url(hashlib.sha256(verifier.encode()).digest())
    return verifier, challenge


def discover(issuer: str) -> dict:
    url = issuer.rstrip("/") + "/.well-known/openid-configuration"
    with urllib.request.urlopen(url, timeout=15) as resp:
        return json.load(resp)


def auth_url(endpoint: str, client_id: str, scope: str, state: str, challenge: str, connector: str | None) -> str:
    params = {
        "client_id": client_id,
        "redirect_uri": REDIRECT_URI,
        "response_type": "code",
        "scope": scope,
        "state": state,
        "code_challenge": challenge,
        "code_challenge_method": "S256",
    }
    if connector:
        params["connector_id"] = connector
    return endpoint + "?" + urllib.parse.urlencode(params)


def wait_for_code(expected_state: str) -> str:
    result: dict = {}

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):  # noqa: N802 (http.server naming)
            query = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
            result.update({k: v[0] for k, v in query.items()})
            self.send_response(200)
            self.send_header("Content-Type", "text/plain")
            self.end_headers()
            self.wfile.write(b"Login finished. Return to the terminal.\n")

        def log_message(self, *args):
            pass

    with http.server.HTTPServer((REDIRECT_HOST, REDIRECT_PORT), Handler) as server:
        while "code" not in result and "error" not in result:
            server.handle_request()

    if "error" in result:
        sys.exit(f"login failed: {result.get('error')}: {result.get('error_description', '')}")
    if result.get("state") != expected_state:
        sys.exit("login failed: state mismatch")
    return result["code"]


def exchange(token_endpoint: str, client_id: str, code: str, verifier: str) -> dict:
    body = urllib.parse.urlencode({
        "grant_type": "authorization_code",
        "code": code,
        "redirect_uri": REDIRECT_URI,
        "client_id": client_id,
        "code_verifier": verifier,
    }).encode()
    req = urllib.request.Request(token_endpoint, data=body, method="POST")
    req.add_header("Content-Type", "application/x-www-form-urlencoded")
    with urllib.request.urlopen(req, timeout=15) as resp:
        return json.load(resp)


def claims(jwt: str) -> dict:
    payload = jwt.split(".")[1]
    payload += "=" * (-len(payload) % 4)
    return json.loads(base64.urlsafe_b64decode(payload))


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--issuer", required=True, help="Dex issuer URL, for example https://dex.example.com")
    parser.add_argument("--client-id", default="login-check")
    parser.add_argument("--scope", default="openid profile groups")
    parser.add_argument("--connector", help="Dex connector ID, to skip Dex's connector list")
    args = parser.parse_args()

    config = discover(args.issuer)
    verifier, challenge = pkce_pair()
    state = secrets.token_urlsafe(16)

    print("Open this URL in a browser on this machine and sign in:\n")
    print(auth_url(config["authorization_endpoint"], args.client_id, args.scope, state, challenge, args.connector))
    print(f"\nWaiting for the redirect to {REDIRECT_URI} ...", flush=True)

    code = wait_for_code(state)
    tokens = exchange(config["token_endpoint"], args.client_id, code, verifier)
    print(json.dumps(claims(tokens["id_token"]), indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
