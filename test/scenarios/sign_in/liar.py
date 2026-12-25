"""A provider that signs whatever a case wants. Keycloak never gives a wrong token, so
only this shows that the hub refuses one."""

import base64
import hashlib
import hmac
import json
import re
import ssl
import threading
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from stack import HUB, Browser, openssl, same

PORT = 4322
ISSUER = f"https://liar.test:{PORT}"
CLIENT = "kumoren"


def text(raw):
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode()


class Liar:
    def __init__(self, stack):
        self.files = stack.files
        self.client_secret = stack.settings["KUMOREN_OIDC_CLIENT_SECRET"]
        for name in ("liar", "stranger"):
            openssl("genrsa", "-out", str(self.files / f"{name}.key"), "2048")
        modulus = openssl("rsa", "-in", str(self.files / "liar.key"), "-noout", "-modulus")
        number = bytes.fromhex(re.search(rb"Modulus=([0-9A-F]+)", modulus)[1].decode())
        self.key = {"kty": "RSA", "alg": "RS256", "use": "sig", "kid": "liar",
                    "n": text(number), "e": "AQAB"}
        self.nonce = None
        self.refresh = "right"
        # The domain that Google names for an account of a company.
        self.hd = None

    def claims(self):
        now = int(time.time())
        return {"iss": ISSUER, "sub": "carol", "aud": CLIENT, "exp": now + 300, "iat": now,
                "nonce": self.nonce, "name": "Carol Example"} | (
                    {"hd": self.hd} if self.hd else {})

    def sign(self, claims, key="liar", algorithm="RS256"):
        head = {"alg": algorithm, "typ": "JWT", "kid": "liar"}
        body = ".".join(text(json.dumps(part).encode()) for part in (head, claims))
        if algorithm == "none":
            return body + "."
        if algorithm == "HS256":
            secret = self.client_secret.encode()
            return f"{body}.{text(hmac.new(secret, body.encode(), hashlib.sha256).digest())}"
        signature = openssl("dgst", "-sha256", "-sign", str(self.files / f"{key}.key"),
                            given=body.encode())
        return f"{body}.{text(signature)}"

    def token(self, case):
        """The case is the code of the return, or the refresh token of the session."""
        right = self.claims()
        without = lambda name: {key: value for key, value in right.items() if key != name}
        return {
            "right": lambda: self.sign(right),
            "issuer": lambda: self.sign(right | {"iss": "https://other.test"}),
            "audience": lambda: self.sign(right | {"aud": "another-client"}),
            "more-audiences": lambda: self.sign(right | {"aud": [CLIENT, "another-client"]}),
            "party": lambda: self.sign(right | {"azp": "another-client"}),
            "expired": lambda: self.sign(right | {"exp": right["iat"] - 60}),
            "nonce": lambda: self.sign(right | {"nonce": "another"}),
            "no-nonce": lambda: self.sign(without("nonce")),
            "no-subject": lambda: self.sign(without("sub")),
            "stranger": lambda: self.sign(right, key="stranger"),
            "unsigned": lambda: self.sign(right, algorithm="none"),
            "shared-secret": lambda: self.sign(right, algorithm="HS256"),
            "somebody-else": lambda: self.sign(right | {"sub": "dave"}),
        }[case]()

    def answer(self, path, form):
        if path == "/.well-known/openid-configuration":
            # As Microsoft Entra ID, it names neither refresh tokens nor PKCE.
            return {
                "issuer": ISSUER, "authorization_endpoint": f"{ISSUER}/authorize",
                "token_endpoint": f"{ISSUER}/token", "jwks_uri": f"{ISSUER}/keys",
                "response_types_supported": ["code"], "subject_types_supported": ["public"],
                "id_token_signing_alg_values_supported": ["RS256"],
                "scopes_supported": ["openid", "profile"],
            }
        if path == "/keys":
            return {"keys": [self.key]}
        case = form["code"] if "code" in form else self.refresh
        return {"access_token": "access", "token_type": "Bearer", "expires_in": 300,
                "refresh_token": "refresh", "id_token": self.token(case)}

    def __enter__(self):
        liar = self

        class Handler(BaseHTTPRequestHandler):
            def reply(self):
                size = int(self.headers.get("content-length", 0))
                form = dict(urllib.parse.parse_qsl(self.rfile.read(size).decode()))
                body = json.dumps(liar.answer(self.path, form)).encode()
                self.send_response(200)
                self.send_header("content-type", "application/json")
                self.send_header("content-length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            do_GET = do_POST = reply

            def log_message(self, *_):
                pass

        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(self.files / "server.crt", self.files / "server.key")
        # The hub comes from a container, so 127.0.0.1 is not enough.
        self.server = ThreadingHTTPServer(("0.0.0.0", PORT), Handler)
        self.server.socket = context.wrap_socket(self.server.socket, server_side=True)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        return self

    def __exit__(self, *_):
        self.server.shutdown()


WRONG = (
    "issuer", "audience", "more-audiences", "party", "expired", "nonce", "no-nonce",
    "no-subject", "stranger", "unsigned", "shared-secret",
)


def return_with(liar, browser, case):
    asked = dict(urllib.parse.parse_qsl(urllib.parse.urlsplit(browser.begin()).query))
    same(asked.get("code_challenge_method"), "S256", "PKCE")
    liar.nonce = asked["nonce"]
    return browser.open(f"{HUB}/auth/callback?" + urllib.parse.urlencode(
        {"state": asked["state"], "code": case})).status


def scenario(stack):
    before = Browser(stack)
    with Liar(stack) as liar:
        stack.settings["KUMOREN_OIDC_ISSUER"] = ISSUER
        stack.compose("up", "--detach", "--wait", "hub")
        stack.until(lambda: before.open(f"{HUB}/login/company").status == 303,
                    "settings of the other provider in the hub")
        # Without this control every refusal below could have another reason.
        carol = Browser(stack)
        same(return_with(liar, carol, "right"), 303, "a right token")
        same(carol.is_in(), True, "Carol")
        for case in WRONG:
            browser = Browser(stack)
            same(return_with(liar, browser, case), 403, f"a wrong token: {case}")
            same(browser.is_in(), False, f"the browser with a wrong token: {case}")
        print(f"ok: {len(WRONG)} kinds of wrong tokens give no session")

        stack.quarter_passes()
        same(carol.is_in(), True, "Carol after a right answer")
        liar.refresh = "somebody-else"
        stack.quarter_passes()
        same(carol.is_in(), False, "Carol after a token of somebody else")
        print("ok: a token of somebody else ends the session")
        only_people_of_the_company(stack, liar)


def only_people_of_the_company(stack, liar):
    """With the settings for a provider that signs in anybody, such as Google."""
    stack.settings["KUMOREN_OIDC_PARAMS"] = "access_type=offline prompt=consent"
    stack.settings["KUMOREN_OIDC_REQUIRED_CLAIM"] = "hd=acme.test"
    stack.compose("up", "--detach", "--wait", "hub")
    probe = Browser(stack)
    stack.until(lambda: probe.open(f"{HUB}/login/company").status == 303,
                "settings of the provider in the hub")
    asked = dict(urllib.parse.parse_qsl(urllib.parse.urlsplit(probe.begin()).query))
    same((asked.get("access_type"), asked.get("prompt")), ("offline", "consent"),
         "the parameters of the installation")

    liar.refresh = "right"
    for domain in (None, "other.test"):
        liar.hd = domain
        stranger = Browser(stack)
        same(return_with(liar, stranger, "right"), 403, f"a sign-in with the domain {domain}")
        same(stranger.is_in(), False, f"the browser with the domain {domain}")
    liar.hd = "acme.test"
    carol = Browser(stack)
    same(return_with(liar, carol, "right"), 303, "a sign-in with the domain of the company")
    stack.quarter_passes()
    same(carol.is_in(), True, "Carol while the provider names the domain")
    liar.hd = None
    stack.quarter_passes()
    same(carol.is_in(), False, "Carol after the provider names no domain")
    print("ok: only an account with the required claim gets in and stays in")
