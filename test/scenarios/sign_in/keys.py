"""Two people connect their own account at Keycloak, and MCP servers get the key of
the person who asks through the real agentgateway (ADR-0063). The scenario takes the
place of the engine. The servers are those of the scenario `mcp_hub`."""

import base64
import http.client
import json
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from stack import HUB, KEYCLOAK, SERVERS_PORT, check, same

sys.path.append(str(Path(__file__).resolve().parents[1] / "mcp_hub"))
import servers  # noqa: E402

NAMES = {"new": servers.NEW, "old": servers.OLD}
CLIENT = {
    "clientId": "mcp", "publicClient": True, "standardFlowEnabled": True,
    "directAccessGrantsEnabled": False,
    "redirectUris": [f"{HUB}/connections/callback/{name}" for name in NAMES],
    "attributes": {"pkce.code.challenge.method": "S256"},
}
OPENID = f"{KEYCLOAK}/realms/acme/protocol/openid-connect"
SIGN_IN = {"authorization_endpoint": f"{OPENID}/auth", "token_endpoint": f"{OPENID}/token",
           "client_id": "mcp", "scope": "openid"}


def ask(method, path, body=None):
    """Asks the servers what they saw."""
    connection = http.client.HTTPConnection("127.0.0.1", SERVERS_PORT, timeout=60)
    try:
        connection.request(method, path, None if body is None else json.dumps(body),
                           {"content-type": "application/json"})
        reply = connection.getresponse()
        return reply.status, reply.read().decode()
    finally:
        connection.close()


class Person:
    """Somebody with a signed-in browser."""

    def __init__(self, browser, name):
        self.browser, self.name = browser, name
        reply = browser.open(f"{HUB}/api/v1/me")
        same(reply.status, 200, f"the session of {name}")
        me = json.loads(reply.text)
        self.id, self.form_key = me["person"]["id"], me["form_key"]

    def api(self, method, path, body=None, wanted=200):
        reply = self.browser.send(
            method, f"{HUB}/api/v1/{path}", None if body is None else json.dumps(body),
            {"content-type": "application/json", "x-form-key": self.form_key,
             "idempotency-key": "scenario"})
        same(reply.status, wanted, f"{method} {path} of {self.name}: {reply.text}")
        return json.loads(reply.text)

    def begin(self, server):
        """Lets Keycloak send the browser back, and returns that address."""
        address = self.api("POST", f"connections/{server}")["address"]
        # Keycloak knows this browser since the sign-in to the hub.
        back = self.browser.pass_keycloak(address, self.name, "")
        check(back.startswith(f"{HUB}/connections/callback/{server}?"), "the way back")
        return back

    def ends(self, back):
        return self.browser.open(back).location

    def connect(self, server):
        same(self.ends(self.begin(server)), "/app/connections?result=connected",
             f"{self.name} connects {server}")

    def connected(self):
        return {one["server"] for one in self.api("GET", "connections")["connections"]
                if one["connected"]}


class Turn:
    """A turn of a person, claimed by the scenario."""

    count = 0

    def __init__(self, stack, person):
        Turn.count += 1
        person.api("POST", f"sessions/keys-{Turn.count}/messages", {"text": "hello"}, 202)
        status, turn = stack.claim()
        same(status, 200, "a claim")
        self.engine = lambda action, body: stack.engine(
            f"{turn['turn_id']}/{action}", turn["token"], body)

    def call(self, server, call_id="c1"):
        arguments = json.dumps({"tool": f"{server}/find", "arguments": {}})
        body = {"call_id": call_id, "tool": "call_tool", "arguments": arguments}
        status, reply = self.engine("send", body)
        while status == 503:  # The engine asks again too.
            time.sleep(0.2)
            status, reply = self.engine("send", body)
        same(status, 200, f"a call: {reply}")
        return reply["content"]

    def end(self):
        same(self.engine("fail", {"code": "scenario_over"})[0], 200, "the end of a turn")


def owners():
    """The keys of the calls that came since the last look, and whose they are."""
    status, text = ask("GET", "/__admin/requests")
    same(status, 200, "the count of the servers")
    same(ask("DELETE", "/__admin/requests")[0], 200, "a new count")
    found = []
    for entry in json.loads(text)["requests"]:
        headers = {key.lower(): value for key, value in entry["request"]["headers"].items()}
        body = entry["request"]["body"]
        if body and json.loads(body)["method"] == "tools/call":
            key = headers.get("authorization", "")
            found.append((owner(key), key))
    return found


def owner(key):
    """Keycloak writes the name of the person into its tokens."""
    if key.count(".") != 2:
        return None
    text = key.split(".")[1]
    return json.loads(base64.urlsafe_b64decode(text + "=" * (-len(text) % 4)))[
        "preferred_username"]


def works(stack, person):
    turn = Turn(stack, person)
    for name in NAMES:
        same(turn.call(name, name), "find worked", f"{name} for {person.name}")
        same([one for one, _ in owners()], [person.name], f"the key at {name}")
    turn.end()


def publish(stack, person):
    """This person is the administrator from now on, as nobody else may publish."""
    hub = ("exec", "-T", "hub", "/app/entrypoint.sh", "run")
    stack.compose(*hub, "administrator", person.id)
    stack.compose("up", "--detach", "--wait", "mcp-servers")
    # Without the services before it, or the hub gets a new container with an empty log.
    stack.compose("up", "--detach", "--no-deps", "mcp-gateway")
    same(ask("POST", "/__admin/mappings/import",
             {"mappings": servers.stubs()})[0], 200, "the servers")
    loads = lambda: stack.compose("logs", "--no-log-prefix", "mcp-gateway").count(
        "loaded config from")
    for name, protocol in NAMES.items():
        stack.until(lambda: loads() > 0, "configuration of the gateway")
        before = loads()
        text = json.loads(servers.server(name, protocol, {"find": "allow"}))
        stack.compose(*hub, "server", "publish", person.id, "company", name, "/dev/stdin",
                      text=json.dumps(text | {"key": SIGN_IN}))
        stack.until(lambda: loads() > before, f"new configuration with {name}")


def refused(stack, person, what):
    turn = Turn(stack, person)
    for name in NAMES:
        found = turn.call(name, name)
        check(found.startswith("not sent: it works after "), f"{what}: {found}")
    same(owners(), [], what)
    turn.end()


def renewed(stack, person):
    """The keys are old: of ten calls at once one asks Keycloak, whose refresh
    tokens work once."""
    turn = Turn(stack, person)
    turn.call("new", "before")
    [(_, before)] = owners()
    stack.sql("update mcp_hub.person_key set expires_at = now()")
    with ThreadPoolExecutor(10) as pool:
        replies = list(pool.map(lambda number: turn.call("new", f"n{number}"), range(10)))
    same(replies, ["find worked"] * 10, "ten calls with an old key")
    found = owners()
    same({one for one, _ in found}, {person.name}, "the new key")
    after = {key for _, key in found}
    check(len(after) == 1 and before not in after, f"{len(after)} keys after a renewal")
    turn.end()


def one_sign_in(stack, sign_in, end_sessions):
    """Eve signs in at Keycloak once and presses no button."""
    browser = sign_in()
    eve = Person(browser, "eve")
    same((browser.accounts, eve.connected()), (sorted(NAMES), set(NAMES)), "the accounts of Eve")
    works(stack, eve)
    print("ok: one sign-in connects every server")

    eve.api("DELETE", "connections/old")
    browser = sign_in()
    eve = Person(browser, "eve")
    same((browser.accounts, eve.connected()), ([], {"new"}), "after Eve left one server")
    turn = Turn(stack, eve)
    check(turn.call("old").startswith("not sent: it works after "), "a server that Eve left")
    turn.end()
    eve.connect("old")
    works(stack, eve)
    print("ok: what a person disconnected comes back only when they connect it")

    end_sessions("eve")
    stack.sql("update mcp_hub.person_key set expires_at = now()")
    browser = sign_in()
    eve = Person(browser, "eve")
    same((browser.accounts, eve.connected()), (sorted(NAMES), set(NAMES)), "the next day")
    works(stack, eve)
    print("ok: a key that ended with its session comes back with the next sign-in")


def scenario(stack, ada_browser, bob_browser, eve_signs_in, end_sessions):
    ada, bob = Person(ada_browser, "ada"), Person(bob_browser, "bob")
    publish(stack, bob)
    refused(stack, ada, "nobody has connected an account")

    # What Keycloak sends to Bob is worth nothing in the browser of Ada.
    stolen = bob.begin("new")
    ada.begin("new")
    same(ada.ends(stolen), "/app/connections?result=attempt_refused", "a stolen return")
    same(ada.connected(), set(), "Ada after a stolen return")
    print("ok: a return works only in the browser that asked")

    for name in NAMES:
        ada.connect(name)
    same((ada.connected(), bob.connected()), (set(NAMES), set()), "who is connected")
    refused(stack, bob, "only Ada has connected an account")
    works(stack, ada)
    for name in NAMES:
        bob.connect(name)
    works(stack, bob)
    works(stack, ada)
    print("ok: each server gets the key of the person who asks, and no other")

    renewed(stack, ada)
    print("ok: an old key is renewed once for many calls")

    for name in NAMES:
        ada.api("DELETE", f"connections/{name}")
    refused(stack, ada, "Ada took the keys back")
    works(stack, bob)
    print("ok: a key that was taken back is gone, and the other one works")

    one_sign_in(stack, eve_signs_in, end_sessions)
