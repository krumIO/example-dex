#!/usr/bin/env python3
"""Drive a complete OIDC login through local Dex containers, without a browser.

Used by validate.sh. It plays the browser and the app: it starts an
authorization request at the Dex under test, follows every redirect, fills in
the password form of the upstream stand-in for Rancher (a Dex that enforces
PKCE S256, like Rancher's provider), exchanges the code, and prints the ID
token's claims as JSON.

Test-only. The upstream stand-in uses Dex's example user and password.
"""

import argparse
import base64
import hashlib
import html.parser
import http.cookiejar
import json
import os
import re
import secrets
import sys
import urllib.error
import urllib.parse
import urllib.request


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


class FormParser(html.parser.HTMLParser):
    def __init__(self):
        super().__init__()
        self.action = None
        self.fields = {}
        self.has_password = False

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if tag == "form" and self.action is None:
            self.action = a.get("action")
        if tag == "input":
            if a.get("type") == "password":
                self.has_password = True
            if a.get("name") and a.get("type") in ("hidden", "submit") and a.get("value") is not None:
                self.fields.setdefault(a["name"], a["value"])
        if tag == "button" and a.get("name") and a.get("value"):
            self.fields.setdefault(a["name"], a["value"])


def page_text(body: str) -> str:
    """The visible text of an HTML error page, without markup or whitespace runs."""
    body = re.sub(r"(?is)<(script|style|head)[^>]*>.*?</\1>", " ", body)
    return re.sub(r"\s+", " ", re.sub(r"<[^>]+>", " ", body)).strip()[-400:]


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def claims(jwt: str) -> dict:
    payload = jwt.split(".")[1]
    payload += "=" * (-len(payload) % 4)
    return json.loads(base64.urlsafe_b64decode(payload))


def main() -> int:
    p = argparse.ArgumentParser()
    p.add_argument("--issuer", required=True)
    p.add_argument("--client-id", required=True)
    p.add_argument("--client-secret-env", help="environment variable holding the client secret (confidential client)")
    p.add_argument("--redirect-uri", required=True)
    p.add_argument("--scope", default="openid profile groups")
    p.add_argument("--connector", help="connector_id to pass to Dex")
    p.add_argument("--no-pkce", action="store_true", help="send no code_challenge, like NeuVector 5.7.0")
    p.add_argument("--username", default="admin@example.com")
    p.add_argument("--password-env", default="E2E_PASSWORD")
    p.add_argument("--trace", action="store_true", help="print each URL visited (host and path only)")
    args = p.parse_args()

    jar = http.cookiejar.CookieJar()
    opener = urllib.request.build_opener(NoRedirect, urllib.request.HTTPCookieProcessor(jar))

    with urllib.request.urlopen(args.issuer.rstrip("/") + "/.well-known/openid-configuration", timeout=10) as r:
        disco = json.load(r)

    verifier = b64url(secrets.token_bytes(32))
    params = {
        "client_id": args.client_id,
        "redirect_uri": args.redirect_uri,
        "response_type": "code",
        "scope": args.scope,
        "state": secrets.token_urlsafe(12),
    }
    if not args.no_pkce:
        params["code_challenge"] = b64url(hashlib.sha256(verifier.encode()).digest())
        params["code_challenge_method"] = "S256"
    if args.connector:
        params["connector_id"] = args.connector
    url = disco["authorization_endpoint"] + "?" + urllib.parse.urlencode(params)
    data = None
    upstream_saw_challenge = None
    approvals = 0

    for _ in range(25):
        if url.startswith(args.redirect_uri):
            break
        if args.trace:
            u = urllib.parse.urlparse(url)
            print(f"-> {u.netloc}{u.path}", file=sys.stderr)
        q = urllib.parse.parse_qs(urllib.parse.urlparse(url).query)
        if "/oidc/auth" in url and "code_challenge_method" in q:
            upstream_saw_challenge = q["code_challenge_method"][0]
        req = urllib.request.Request(url, data=data)
        data = None
        try:
            resp = opener.open(req, timeout=10)
            status, body, headers = resp.status, resp.read().decode(errors="replace"), resp.headers
        except urllib.error.HTTPError as e:
            status, body, headers = e.code, e.read().decode(errors="replace"), e.headers
        if status in (301, 302, 303, 307, 308):
            url = urllib.parse.urljoin(url, headers["Location"])
            continue
        if status != 200:
            print(json.dumps({"error": f"HTTP {status}", "url_path": urllib.parse.urlparse(url).path,
                              "message": page_text(body)}))
            return 1
        form = FormParser()
        form.feed(body)
        if form.has_password:
            fields = dict(form.fields)
            fields.update({"login": args.username, "password": os.environ[args.password_env]})
        elif "/approval" in urllib.parse.urlparse(url).path:
            approvals += 1
            fields = dict(form.fields)
            fields["approval"] = "approve"
        else:
            print(json.dumps({"error": "unexpected page", "url_path": urllib.parse.urlparse(url).path,
                              "message": page_text(body)}))
            return 1
        url = urllib.parse.urljoin(url, form.action or url)
        data = urllib.parse.urlencode(fields).encode()
    else:
        print(json.dumps({"error": "too many redirects"}))
        return 1

    result = urllib.parse.parse_qs(urllib.parse.urlparse(url).query)
    if "error" in result:
        print(json.dumps({"error": result["error"][0], "error_description": result.get("error_description", [""])[0]}))
        return 2

    form = {
        "grant_type": "authorization_code",
        "code": result["code"][0],
        "redirect_uri": args.redirect_uri,
        "client_id": args.client_id,
    }
    if not args.no_pkce:
        form["code_verifier"] = verifier
    req = urllib.request.Request(disco["token_endpoint"], data=urllib.parse.urlencode(form).encode(), method="POST")
    if args.client_secret_env:
        cred = f"{urllib.parse.quote(args.client_id)}:{urllib.parse.quote(os.environ[args.client_secret_env])}"
        req.add_header("Authorization", "Basic " + base64.b64encode(cred.encode()).decode())
    try:
        with urllib.request.urlopen(req, timeout=10) as r:
            tokens = json.load(r)
    except urllib.error.HTTPError as e:
        print(json.dumps({"error": f"token endpoint HTTP {e.code}", "body": e.read().decode()[:300]}))
        return 3

    c = claims(tokens["id_token"])
    out = {k: c.get(k) for k in ("iss", "aud", "name", "email", "groups")}
    out["upstream_code_challenge_method"] = upstream_saw_challenge
    out["approval_screens"] = approvals
    print(json.dumps(out, sort_keys=True))
    return 0


if __name__ == "__main__":
    sys.exit(main())
