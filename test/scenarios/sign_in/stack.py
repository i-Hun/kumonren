"""The hub and Keycloak in Compose, a browser, and the certificates between them."""

import html
import http.client
import json
import os
import re
import secrets
import ssl
import subprocess
import sys
import tempfile
import time
import urllib.parse
from pathlib import Path

HERE = Path(__file__).resolve().parent
COMPOSE = HERE.parents[2] / "deploy/compose/compose.yaml"
HUB_PORT = int(os.environ.get("SCENARIO_HUB_PORT", "4320"))
KEYCLOAK_PORT = int(os.environ.get("SCENARIO_KEYCLOAK_PORT", "4321"))
SERVERS_PORT = int(os.environ.get("SCENARIO_SERVERS_PORT", "4323"))
HUB = "https://hub.test"
KEYCLOAK = f"https://keycloak.test:{KEYCLOAK_PORT}"
SECRETS = (
    "POSTGRES_PASSWORD", "KUMOREN_TOKEN", "LAUNCHER_TOKEN", "KUMOREN_ENGINE_TOKEN",
    "KUMOREN_TURN_KEY", "KUMOREN_MODEL_KEY", "KUMOREN_MCP_SECRET",
    "KUMOREN_MCP_SESSION_KEY", "KUMOREN_GARAGE_KEY", "KUMOREN_OIDC_CLIENT_SECRET",
    "KUMOREN_GRANT_SECRET", "KUMOREN_MATTERMOST_TOKEN", "SCENARIO_ADMIN_PASSWORD",
)
MODEL = {
    "KUMOREN_MODEL": "unused", "KUMOREN_MODEL_PROFILE": "guided",
    "KUMOREN_PRICE_VERSION": "unused",
    "KUMOREN_INPUT_PRICE": "1", "KUMOREN_OUTPUT_PRICE": "1",
    "KUMOREN_MAX_OUTPUT_TOKENS": "1000", "KUMOREN_CONTEXT_TOKENS": "32000",
    "KUMOREN_MODEL_URL": "http://provider:8080/v1", "KUMOREN_MODEL_TIMEOUT_SECONDS": "20",
    # The scenario renews no claim.
    "KUMOREN_CLAIM_SECONDS": "900", "KUMOREN_BUDGET_MICRO": "1000",
    "KUMOREN_TURN_LIMIT_MICRO": "100", "KUMOREN_TURN_REQUEST_LIMIT": "4",
}


def check(holds, message):
    if not holds:
        raise AssertionError(message)


def same(found, wanted, what):
    check(found == wanted, f"{what}: found {found!r}, expected {wanted!r}")


def openssl(*arguments, given=None):
    return subprocess.run(["openssl", *arguments], input=given, check=True,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE).stdout


class Stack:
    def __init__(self, realm):
        """`realm` makes the realm of Keycloak from the secret of the hub."""
        self.realm = realm
        self.settings = {name: secrets.token_hex(32) for name in SECRETS} | MODEL | {
            "SCENARIO_HUB_PORT": str(HUB_PORT),
            "SCENARIO_KEYCLOAK_PORT": str(KEYCLOAK_PORT),
            "SCENARIO_SERVERS_PORT": str(SERVERS_PORT),
            "KUMOREN_OIDC_ISSUER": f"{KEYCLOAK}/realms/acme",
            "KUMOREN_OIDC_CLIENT_ID": "kumoren",
            "KUMOREN_PUBLIC_URL": HUB,
            # Only a surface without a browser makes the hub ask for a grant. This
            # one is never reached: no name under .invalid exists.
            "KUMOREN_MATTERMOST_URL": "https://mattermost.invalid",
        }

    def __enter__(self):
        self.directory = tempfile.TemporaryDirectory()
        self.files = Path(self.directory.name)
        self.files.chmod(0o755)
        self.settings["SCENARIO_FILES"] = str(self.files)
        # Without its own file Compose would read deploy/compose/.env.
        (self.files / "empty.env").touch()
        self.certificates()
        realm = self.realm(self.settings["KUMOREN_OIDC_CLIENT_SECRET"])
        (self.files / "realm.json").write_text(json.dumps(realm))
        self.tls = ssl.create_default_context(cafile=self.files / "ca.crt")
        try:
            self.remove()
            self.compose("up", "--build", "--detach", "--wait", "hub", "keycloak")
        except BaseException:
            self.__exit__(*sys.exc_info())
            raise
        return self

    def __exit__(self, kind, error, trace):
        try:
            if kind:
                print(self.hidden(self.compose("logs", "--no-color", "--tail", "80")),
                      file=sys.stderr)
            self.remove()
        finally:
            self.directory.cleanup()

    def certificates(self):
        """An authority for this run and one certificate for both providers."""
        at = lambda name: str(self.files / name)
        openssl("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2",
                "-subj", "/CN=scenario", "-keyout", at("ca.key"), "-out", at("ca.crt"),
                # Python 3.13 and later refuse an authority without it.
                "-addext", "keyUsage=critical,keyCertSign,cRLSign")
        openssl("req", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=keycloak.test",
                "-keyout", at("server.key"), "-out", at("server.csr"))
        (self.files / "names").write_text("subjectAltName=DNS:keycloak.test,DNS:liar.test\n")
        openssl("x509", "-req", "-in", at("server.csr"), "-CA", at("ca.crt"), "-CAkey",
                at("ca.key"), "-days", "2", "-extfile", at("names"), "-out", at("server.crt"))
        # Keycloak runs as a user of its own. The keys die with this run.
        (self.files / "server.key").chmod(0o644)

    def remove(self):
        self.compose("down", "--volumes", "--remove-orphans")

    def compose(self, *arguments, text=None):
        command = [
            "docker", "compose", "--project-name", "kumoren-sign-in",
            "--env-file", str(self.files / "empty.env"),
            "--file", str(COMPOSE), "--file", str(HERE / "compose.yaml"), *arguments,
        ]
        done = subprocess.run(command, env=os.environ | self.settings, input=text, text=True,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if done.returncode:
            raise RuntimeError(f"docker compose {arguments[0]} failed:\n{self.hidden(done.stderr)}")
        return done.stdout

    def hidden(self, text):
        for name in SECRETS:
            text = text.replace(self.settings[name], f"<{name}>")
        return text

    def sql(self, statement):
        """Runs one statement and returns its lines, columns between bars."""
        printed = self.compose(
            "exec", "-T", "postgres", "psql", "--username=kumoren", "--dbname=kumoren",
            "--no-psqlrc", "--quiet", "--tuples-only", "--no-align",
            "--set=ON_ERROR_STOP=1", text=statement + ";\n")
        return printed.split()

    def quarter_passes(self):
        """As if 15 minutes had passed since the provider confirmed everybody."""
        self.sql("update people.browser_session set confirmed_at = "
                 "confirmed_at - interval '15 minutes'")

    def engine(self, path, token, body=None):
        """The status and the answer of a request of an engine."""
        connection = self.connect("hub.test")
        try:
            connection.request(
                "POST", f"/internal/v1/turns/{path}", json.dumps(body or {}),
                {"authorization": f"Bearer {token}", "content-type": "application/json",
                 "idempotency-key": secrets.token_hex(16)})
            response = connection.getresponse()
            text = response.read()
            return response.status, json.loads(text) if text else None
        finally:
            connection.close()

    def claim(self):
        return self.engine("claim", self.settings["KUMOREN_ENGINE_TOKEN"])

    def until(self, holds, what, seconds=120):
        deadline = time.monotonic() + seconds
        while True:
            try:
                if holds():
                    return
            except OSError:
                pass
            check(time.monotonic() < deadline, f"no {what} after {seconds} s")
            time.sleep(1)

    def connect(self, host):
        if host == "hub.test":
            # An installation has HTTPS in front of the hub.
            return http.client.HTTPConnection("127.0.0.1", HUB_PORT, timeout=40)
        connection = http.client.HTTPSConnection("keycloak.test", KEYCLOAK_PORT, timeout=40,
                                                 context=self.tls)
        connection._create_connection = lambda address, *rest: (
            http.client.socket.create_connection(("127.0.0.1", KEYCLOAK_PORT), *rest))
        return connection


class Reply:
    def __init__(self, response):
        self.status = response.status
        self.headers = response.headers
        self.text = response.read().decode("utf-8", "replace")
        self.location = response.headers.get("location")
        self.cookies = response.headers.get_all("set-cookie") or []

    def sign_in_failure(self, code, what):
        same((self.status, self.location), (303, f"/app/?signin={code}"), what)

    def field(self, name):
        found = re.search(rf'name="{name}"[^>]*value="([^"]*)"', self.text)
        check(found, f"no field {name}")
        return html.unescape(found[1])


class Browser:
    """Keeps cookies for each host and follows no redirect by itself."""

    def __init__(self, stack):
        self.stack = stack
        self.cookies = {}

    def open(self, url, form=None):
        if form is None:
            return self.send("GET", url)
        return self.send("POST", url, urllib.parse.urlencode(form),
                         {"content-type": "application/x-www-form-urlencoded"})

    def send(self, method, url, body=None, more=None):
        parts = urllib.parse.urlsplit(url)
        kept = self.cookies.setdefault(parts.hostname, {})
        headers = {"host": parts.netloc, **(more or {}),
                   "cookie": "; ".join(f"{name}={value}" for name, value in kept.items())}
        connection = self.stack.connect(parts.hostname)
        try:
            target = (parts.path or "/") + (f"?{parts.query}" if parts.query else "")
            connection.request(method, target, body, headers)
            reply = Reply(connection.getresponse())
        finally:
            connection.close()
        for header in reply.cookies:
            pair, _, rest = header.partition(";")
            name, _, value = pair.partition("=")
            if "max-age=0" in rest.lower():
                kept.pop(name, None)
            else:
                kept[name] = value
        return reply

    def ready(self, issuer=KEYCLOAK):
        reply = self.open(f"{HUB}/login/company")
        return reply.status == 303 and (reply.location or "").startswith(f"{issuer}/")

    def begin(self):
        """The address of the provider to which the hub sends this browser."""
        reply = self.open(f"{HUB}/login/company")
        same(reply.status, 303, "the start of a sign-in")
        return reply.location

    def pass_keycloak(self, address, name, password):
        """Signs in at Keycloak and returns the address back to the hub."""
        reply = self.follow(self.open(address))
        if reply.status == 200:  # Otherwise Keycloak still knows this browser.
            action = html.unescape(re.search(r'action="([^"]+)"', reply.text)[1])
            reply = self.follow(self.open(action, {"username": name, "password": password}))
        title = re.search(r"<title>(.*?)</title>", reply.text, re.DOTALL)
        check((reply.location or "").startswith(f"{HUB}/"),
              f"{name} got no further at Keycloak than {title and title[1].strip()!r}, "
              f"{reply.status}")
        return reply.location

    def follow(self, reply):
        """The next page of Keycloak, or its redirect to the hub."""
        while (reply.location or "").startswith(f"{KEYCLOAK}/"):
            reply = self.open(reply.location)
        return reply

    def sign_in(self, name, password):
        back = self.pass_keycloak(self.begin(), name, password)
        reply = self.open(back)
        if (reply.location or "").startswith(f"{KEYCLOAK}/"):
            # For the grant the hub sends the browser there once more, and Keycloak
            # answers without a page.
            silent = self.follow(reply)
            path = self.stack.settings.get("KUMOREN_OIDC_CALLBACK_PATH", "/auth/callback")
            check((silent.location or "").startswith(f"{HUB}{path}?"),
                  f"the grant of {name} stopped at Keycloak: {silent.status}")
            reply = self.open(silent.location)
        same(reply.status, 303, f"the return of {name}")
        # A hub without MCP servers leads straight to the first page.
        self.accounts = self.pass_accounts(name) if reply.location != "/" else []
        return back

    def pass_accounts(self, name):
        """The hub leads the browser to the provider of each MCP server. Keycloak knows
        the person already, so it shows no page."""
        passed = []
        key = json.loads(self.open(f"{HUB}/api/v1/me").text)["form_key"]
        while True:
            page = self.open(f"{HUB}/login/accounts")
            same(page.location, "/app/accounts", "the page between providers")
            reply = self.send("POST", f"{HUB}/api/v1/login/accounts", more={"x-form-key": key})
            same(reply.status, 200, f"the way of {name} to a provider")
            step = json.loads(reply.text)
            if "server" not in step:
                same(step["address"], "/", f"the end of the sign-in of {name}")
                return passed
            back = self.follow(self.open(step["address"]))
            check((back.location or "").startswith(f"{HUB}/connections/callback/"),
                  f"Keycloak asked {name} again: {back.status}")
            passed.append(urllib.parse.urlsplit(back.location).path.rpartition("/")[2])
            same(self.open(back.location).location, "/login/accounts", "the way on")

    def is_in(self):
        """Whether the first page knows the person, or the status of a refusal."""
        page = self.open(f"{HUB}/")
        if page.status != 200:
            return page.status
        return "Signed in as" in page.text
