#!/usr/bin/env python3
"""Calls of MCP servers with the real hub and the real agentgateway. The servers
count what reaches them.

An approved call is sent at most once, only by the gateway and only with a yes
of the hub. For the
last case the real engine runs. Before it the scenario is the engine, and also
somebody with the token of a turn who calls the gateway without the hub.
"""

import argparse
import http.client
import json
import socket
import ssl
import time
from concurrent.futures import ThreadPoolExecutor

import provider
import recovery
import servers
from certificates import Certificates
from stack import PORTS, Stack, ask, check, same, until

TOOLS = {"find": "allow", "drop": "ask", "busy": "allow", "broken": "allow", "slow": "ask",
         **dict.fromkeys(provider.NAMES, "allow")}
KEY = "key-of-new"
# In the header that also brings the token of the turn to the gateway.
OLD_KEY = "Bearer key-of-old"


class Turn:
    """A turn of its own session, claimed by this scenario."""

    count = 0

    def __init__(self, stack, message="hello"):
        Turn.count += 1
        self.stack = stack
        self.session = f"mcp-{Turn.count}"
        status, text = self.person("POST", "/messages", {"text": message})
        same(status, 202, f"a message: {text}")
        self.claim()

    def person(self, method, path, body=None):
        return ask("SCENARIO_HUB_PORT", method, f"/api/v1/sessions/{self.session}{path}", body, {
            "authorization": f"Bearer {self.stack.settings['KUMONREN_TOKEN']}",
            "idempotency-key": "message"})

    def claim(self):
        Turn.count += 1
        status, text = ask("SCENARIO_HUB_PORT", "POST", "/internal/v1/turns/claim", {}, {
            "authorization": f"Bearer {self.stack.settings['KUMONREN_ENGINE_TOKEN']}",
            "idempotency-key": f"claim-{Turn.count}"})
        same(status, 200, f"a claim: {text}")
        self.id, self.token = json.loads(text)["turn_id"], json.loads(text)["token"]

    def engine(self, action, body):
        return ask("SCENARIO_HUB_PORT", "POST", f"/internal/v1/turns/{self.id}/{action}", body, {
            "authorization": f"Bearer {self.token}", "idempotency-key": action})

    def use(self, tool, call_id="c1", /, **arguments):
        """One of the three tools of the model: the state and the text."""
        body = {"call_id": call_id, "tool": tool, "arguments": json.dumps(arguments)}
        status, text = self.engine("send", body)
        while status == 503:  # The engine asks again too.
            time.sleep(0.2)
            status, text = self.engine("send", body)
        same(status, 200, f"{tool}: {text}")
        reply = json.loads(text)
        return reply["state"], reply.get("content")

    def call(self, tool, call_id="c1", /, **arguments):
        return self.use("call_tool", call_id, tool=tool, arguments=arguments)

    def decide(self, tool, decision, call_id="c1", **arguments):
        """The person answers the question about this call."""
        same(self.call(tool, call_id, **arguments)[0], "waiting", f"{tool} before a yes")
        same(self.engine("wait", {})[0], 200, "the wait")
        messages = json.loads(self.person("GET", "")[1])["messages"]
        card = [message["turn"]["approval"] for message in messages if message.get("turn")][-1]
        same((card["tool"], json.loads(card["arguments"])), (tool, arguments), "the card")
        status, text = self.person("POST", f"/turns/{self.id}/approvals/{card['id']}", {
            "decision": decision, "action_digest": card["action_digest"]})
        same(status, 200, f"an answer: {text}")
        self.claim()

    def straight(self, tool, call_id="c1", token=None, key=None, **arguments):
        """The gateway without the hub in front of it."""
        name = tool.replace("/", "_")
        protocol = servers.OLD if tool.startswith("old/") else servers.NEW
        meta = {"kumonren.dev/call": call_id}
        if protocol == servers.NEW:
            field = "io.modelcontextprotocol/"
            meta |= {f"{field}protocolVersion": protocol, f"{field}clientCapabilities": {},
                     f"{field}clientInfo": {"name": "scenario", "version": "1"}}
        return ask("SCENARIO_GATEWAY_PORT", "POST", "/mcp", {
            "jsonrpc": "2.0", "id": 1, "method": "tools/call",
            "params": {"name": name, "arguments": arguments, "_meta": meta}}, {
            "accept": "application/json, text/event-stream",
            "authorization": f"Bearer {token or self.token}",
            "mcp-protocol-version": protocol, "mcp-method": "tools/call", "mcp-name": name,
            **({"x-kumonren-key": key} if key else {})})

    def end(self):
        same(self.engine("fail", {"code": "scenario_over"})[0], 200, "the end of a turn")

    def ended(self):
        """Ends the turn, or tells that the hub is not up yet."""
        try:
            status = self.engine("fail", {"code": "scenario_over"})[0]
        except (OSError, http.client.HTTPException):
            return False
        return status == 200


def requests():
    """What came to the servers since the last look."""
    status, text = ask("SCENARIO_SERVERS_PORT", "GET", "/__admin/requests")
    same(status, 200, "the count of the servers")
    return [entry["request"] for entry in json.loads(text)["requests"]]


def seen(method="tools/call"):
    """The requests with this method of MCP."""
    return [request for request in requests()
            if request["body"] and json.loads(request["body"])["method"] == method]


def sent(count, what):
    """How many calls the servers got since the last time, and forgets them."""
    found = seen()
    same(len(found), count, f"calls sent: {what}")
    same(ask("SCENARIO_SERVERS_PORT", "DELETE", "/__admin/requests")[0], 200, "a new count")
    print(f"ok: {count} sent: {what}")
    return found


def header(request, name):
    return {key.lower(): value for key, value in request["headers"].items()}.get(name)


def change(stack, command, name, *more, text=None):
    """A command for a server, until the gateway has read of it."""
    before = stack.loads()
    stack.operator(command, "local", "company", name, *more, text=text)
    until(lambda: stack.loads() > before, f"new configuration after {command} {name}")


def a_yes(stack):
    turn = Turn(stack)
    state, found = turn.use("find_tools", text="find customers")
    check(state == "done" and "new/find: " in found and "object" not in found, found)
    described = turn.use("describe_tool", tool="new/drop")[1]
    check("a person has to allow" in described and '"object"' in described, described)
    sent(0, "find and describe")
    same(turn.call("new/find", id=7), ("done", "find worked"), "an allowed tool")
    [call] = sent(1, "a yes of the hub")
    same(json.loads(call["body"])["params"]["arguments"], {"id": 7}, "arguments")
    same(header(call, "x-key"), KEY, "the key of the server")
    same(header(call, "authorization"), None, "the token at the server")
    same(turn.call("new/find", id=7), ("done", "find worked"), "the same call again")
    sent(0, "the same call again")
    turn.end()


def a_no(stack):
    turn = Turn(stack)
    for tool in ("new/drop", "new/find"):
        check("needs_yes" in turn.straight(tool)[1], f"{tool} past the hub")
    sent(0, "calls that the hub did not make, past the hub")
    same(turn.straight("new/find", token="no.token.at-all")[0], 401, "a forged token")
    sent(0, "a forged token")
    check("unknown_tool" in turn.straight("new/other")[1], "a tool that is not offered")
    sent(0, "a tool that the catalog does not have")
    turn.decide("new/drop", "deny", id=1)
    check("denied" in turn.call("new/drop", id=1)[1], "after a no")
    turn.straight("new/drop", id=1)
    sent(0, "a no of a person, also past the hub")
    change(stack, "off", "new")
    check("no such tool" in turn.call("new/find", "c2")[1], "a server that is off")
    turn.straight("new/find", "c2")
    sent(0, "a server that was switched off")
    change(stack, "on", "new")
    same(turn.person("POST", f"/turns/{turn.id}/stop", {})[0], 200, "a stop")
    check("turn_over" in turn.straight("new/find")[1], "a stopped turn")
    sent(0, "a turn that was stopped")
    same(turn.engine("stopped", {})[0], 200, "the end of a stopped turn")


def one_yes(stack):
    """An approved call goes out at most once, whoever sends it how often."""
    turn = Turn(stack)
    turn.decide("new/drop", "approve", id=1, note="é")
    check("needs_yes" in turn.straight("new/drop", id=2)[1], "other arguments")
    sent(0, "a yes for other arguments")
    with ThreadPoolExecutor(20) as pool:
        replies = list(pool.map(lambda _: turn.call("new/drop", id=1, note="é"), range(20)))
    check(any(reply == ("done", "drop worked") for reply in replies), f"replies: {replies}")
    check(all(state == "unknown" or text == "drop worked" for state, text in replies), replies)
    same(turn.call("new/drop", id=1, note="é"), ("done", "drop worked"), "again")
    check("needs_yes" in turn.straight("new/drop", id=1, note="é")[1], "a used yes")
    sent(1, "a yes of a person, for 20 equal calls at once and one past the hub")
    turn.end()


def no_answer_of_the_hub(stack):
    turn = Turn(stack)
    turn.decide("new/drop", "approve", id=1)
    stack.stop_hub()
    turn.straight("new/drop", id=1)
    sent(0, "the hub is down")
    stack.start_hub()
    # The gateway has its connection to the hub when the hub falls silent.
    same(turn.call("new/find", "c2"), ("done", "find worked"), "a hub that is back")
    sent(1, "the hub is back")
    stack.pause_hub()
    started = time.monotonic()
    _, reply = turn.straight("new/drop", id=1)
    check(time.monotonic() - started > 20, "the gateway did not wait for the hub")
    # It must not look like an answer of the tool.
    check("error" in json.loads(reply), f"a late hub: {reply}")
    stack.resume_hub()
    time.sleep(3)
    sent(0, "the hub answers too late")
    # A hub that was silent for so long gives up its leadership and starts again,
    # which takes a busy machine longer than the pause above.
    until(turn.ended, "end of a turn after the silence")


def an_unknown_outcome(stack):
    turn = Turn(stack)
    for tool, what in (("busy", "a server that answers 503"),
                       ("broken", "a server that drops the connection")):
        same(turn.call(f"new/{tool}", tool)[0], "unknown", what)
        same(turn.call(f"new/{tool}", tool)[0], "unknown", what)
        sent(1, what)
    turn.decide("new/slow", "approve")
    with ThreadPoolExecutor(1) as pool:
        lost = pool.submit(lambda: turn.call("new/slow"))
        until(lambda: len(seen()) == 1, "slow call")
        stack.stop_hub()
        check(lost.exception(), "a reply of a hub that was killed")
    # The gateway asks about the result, and nobody is there.
    time.sleep(8)
    stack.start_hub()
    same(turn.call("new/slow")[0], "unknown", "a hub that died during the call")
    sent(1, "the hub fails before it gets the result")
    turn.end()


def an_older_server(stack):
    turn = Turn(stack)
    for number in (1, 2):
        same(turn.call("old/find", f"c{number}"), ("done", "find worked"), "an older server")
    def closed():
        return [request for request in requests() if request["method"] == "DELETE"]
    until(lambda: len(closed()) == 2, "the end of two sessions")
    opened, greeted = seen("initialize"), seen("notifications/initialized")
    ended = closed()
    calls = sent(2, "two calls of a server of 2025-11-25")
    sessions = {header(call, "mcp-session-id") for call in calls}
    check(None not in sessions and len(sessions) == 2 and len(opened) == 2,
          f"sessions {sessions}, opened {len(opened)}")
    print("ok: each call of an older server has a session of its own")
    same(len(greeted), 2, "greetings")
    for request in opened + greeted + calls + ended:
        same(header(request, "authorization"), OLD_KEY, "the key of an older server")
        same(header(request, "x-kumonren-key"), None, "the header of the gateway at a server")
    # A key for another address, as when the gateway has not read of a move yet.
    wrong_destination = "0" * 16
    turn.straight("old/find", "c3", key=f"{wrong_destination} Bearer fixture")
    [greeting] = seen("initialize")
    same(header(greeting, "authorization"), None, "a key for another address")
    same(header(greeting, "x-kumonren-key"), None, "the header of the gateway at a server")
    sent(0, "a call of an older server past the hub, and no key for another address")
    turn.end()


def certificates_of_others(stack):
    turn = Turn(stack)
    made = Certificates(stack.files)
    stack.give_certificates("hub", made.hub)
    stack.give_certificates("gateway", made.gateway)
    same(turn.call("new/find", "ours")[1], "find worked", "certificates of one authority")
    sent(1, "certificates of one authority")
    for side, what, files in made.wrong:
        stack.give_certificates(side, files)
        found = turn.call("new/find", f"wrong {what}")[1]
        check(found.startswith("not sent: "), f"{what}: {found}")
        sent(0, what)
        stack.give_certificates(side, getattr(made, side))
        same(turn.call("new/find", f"right {what}")[1], "find worked", "the right certificate")
        sent(1, "the right certificate again")
    # Whoever has no certificate gets no answer from the hub at all.
    context = ssl._create_unverified_context()
    context.set_alpn_protocols(["h2"])
    try:
        with socket.create_connection(("127.0.0.1", PORTS["SCENARIO_CHANNEL_PORT"]), 10) as plain:
            with context.wrap_socket(plain, server_hostname="hub") as channel:
                channel.sendall(b"PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n" + b"\0\0\0\4\0\0\0\0\0")
                read = channel.recv(100)
    except OSError:
        read = b""
    same(read, b"", "an answer of the hub without a certificate")
    print("ok: the hub answers nobody without a certificate")
    turn.end()


def a_new_secret(stack):
    """The secret that seals the keys is changed, and the previous one removed."""
    stack.change_secret()
    report = stack.operator("reseal")
    check("Sealed again: 2. No key of a server needs the previous secret" in report, report)
    check("Sealed again: 0. " in stack.operator("reseal"), "a second run")
    stack.forget_previous_secret()
    turn = Turn(stack)
    same(turn.call("new/find", id=8), ("done", "find worked"), "a call")
    [call] = sent(1, "a call with the new secret alone")
    same(header(call, "x-key"), KEY, "the key of the server")
    turn.end()


def a_secret_of_a_server(stack):
    """Check schema filtering and opted-in diagnostics in the real engine's
    follow-up request to the model."""
    stack.start_engine()
    session = "/api/v1/sessions/secret"
    person = {"authorization": f"Bearer {stack.settings['KUMONREN_TOKEN']}",
              "idempotency-key": "message"}
    status, text = ask("SCENARIO_HUB_PORT", "POST", f"{session}/messages",
                       {"text": "Look up the customers"}, person)
    same(status, 202, f"a message: {text}")

    def turn():
        read = json.loads(ask("SCENARIO_HUB_PORT", "GET", session, None, person)[1])
        return read["messages"][0].get("turn") or {"state": "waiting"}

    until(lambda: turn()["state"] in ("done", "failed"), "end of the turn", 60)
    same(turn()["state"], "done", f"the turn {turn()}")
    sent(len(provider.NAMES), "one call of each tool that knows a secret")
    status, text = ask("SCENARIO_PROVIDER_PORT", "GET", "/__admin/requests")
    same(status, 200, "the requests to the provider")
    bodies = [entry["request"]["body"] for entry in json.loads(text)["requests"]]
    same(len(bodies), 2, "requests to the provider")
    results = {message["tool_call_id"]: message["content"]
               for body in bodies for message in json.loads(body)["messages"]
               if message["role"] == "tool"}
    # Without them the search below proves nothing.
    check(results["card"].startswith('{"deals":[{"sum":5}],"id":7}\n['), results)
    check(results["lost"].startswith("the tool failed. "), results)
    same(results["diagnostic"], f"the tool failed: {provider.DIAGNOSTIC}", results)
    check("refused" in results, results)
    check(provider.SECRET not in text, f"the provider got the secret: {results}")
    print("ok: the provider got the schema fields and opted-in diagnostics, but no secret")


def configure(stack, model):
    for port, stubs in (("SCENARIO_SERVERS_PORT", servers.stubs()),
                        ("SCENARIO_PROVIDER_PORT", model)):
        same(ask(port, "POST", "/__admin/mappings/import", {"mappings": stubs})[0], 200, port)
    for name, protocol, tools, diagnostics in (
        ("new", servers.NEW, TOOLS, ("diagnostic",)),
        ("old", servers.OLD, {"find": "allow"}, ()),
    ):
        change(stack, "publish", name, "/dev/stdin",
               text=servers.server(name, protocol, tools, show_error_text=diagnostics))
    stack.operator("key", "local", "company", "new", "x-key", "/dev/stdin", text=KEY)
    change(stack, "key", "old", "authorization", "/dev/stdin", text=OLD_KEY)


def calls():
    with Stack() as stack:
        configure(stack, provider.script())
        a_yes(stack)
        a_no(stack)
        one_yes(stack)
        no_answer_of_the_hub(stack)
        an_unknown_outcome(stack)
        an_older_server(stack)
        certificates_of_others(stack)
        a_new_secret(stack)
        # Last: from here on the engine takes every turn.
        a_secret_of_a_server(stack)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--recovery", action="store_true", help="only the two-hub recovery drill")
    if not parser.parse_args().recovery:
        calls()
    with recovery.Cluster() as stack:
        stack.operator_host = stack.leader()
        configure(stack, recovery.script())
        recovery.drill(stack, seen)
    print("mcp hub: ok")


if __name__ == "__main__":
    main()
