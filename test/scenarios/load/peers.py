"""The synthetic side of the load: a model provider, an MCP server and the sign-in provider of
a company, and the launcher of launcher.py. In a container: `python3 /load/peers.py provider`."""

import asyncio
import base64
import hashlib
import json
import os
import re
import ssl
import sys
import time
from collections import Counter
from pathlib import Path

import wire
from launcher import Launcher
from script import (
    ABOUT,
    ANSWER,
    COMPLETION_TOKENS,
    FIRST_BYTE,
    LOOKUP,
    MARKER,
    PIECES,
    PROMPT_TOKENS,
    SERVER,
    STEPS,
    TOOL,
    TOOL_CALL,
    answer_text,
)
from wire import Reply, json_reply, same_secret

# A line of `find_tools`: the name, whether a person is asked, and the description.
FOUND = re.compile(rf"^([\w-]+/{TOOL})(?: \([^)]*\))?: ", re.MULTILINE)


def call_id(marker, step):
    return f"call-{marker}-{step}"


class Provider:
    """An OpenAI-compatible model that follows STEPS. `pace` 1 is the real time."""

    def __init__(self, key, pace=1):
        self.key = key
        self.pace = pace
        self.arrivals = Counter()
        self.looked_up = set()  # Markers whose record came back from the MCP server.
        self.busy = self.busy_peak = 0

    def stats(self):
        markers = Counter()
        for (marker, _), count in self.arrivals.items():
            markers[marker] += count
        return {"calls": self.arrivals.total(), "busy_peak": self.busy_peak,
                "repeated": [[*step, n] for step, n in self.arrivals.items() if n > 1],
                "arrivals": markers, "looked_up": sorted(self.looked_up)}

    async def handle(self, request):
        if request.path == "/healthz":
            return Reply()
        if (request.method, request.path) != ("POST", "/v1/chat/completions"):
            return Reply(404)
        if not same_secret(request.headers.get("authorization"), f"Bearer {self.key}"):
            return Reply(401)
        asked = json.loads(request.body)
        messages = asked["messages"]
        # The hub adds words of its own in the role of the user. They have no marker.
        questions = [(at, found[0]) for at, message in enumerate(messages)
                     if message["role"] == "user"
                     and (found := MARKER.search(json.dumps(message)))]
        if not questions:
            return json_reply(400, {"error": "no question has a marker"})
        last, marker = questions[-1]
        offered = {tool["function"]["name"] for tool in asked.get("tools", ())}
        steps = STEPS["personal" if "tasks" in offered else "team"]
        results = [message for message in messages[last:] if message["role"] == "tool"]
        step = min(len(results), len(steps) - 1)
        self.arrivals[marker, step] += 1
        delta, finish = self.reply(marker, step, steps[step], messages, results)
        await self.work(FIRST_BYTE)
        pieces, seconds = self.pieces(delta)
        if asked.get("stream"):
            return Reply(200, self.stream(asked["model"], pieces, seconds, finish),
                         "text/event-stream")
        await self.work(seconds)
        return json_reply(200, {
            "id": marker, "object": "chat.completion", "model": asked["model"],
            "choices": [{"index": 0, "finish_reason": finish,
                         "message": {"role": "assistant", "content": "", **delta}}],
            "usage": self.usage()})

    def reply(self, marker, step, tool, messages, results):
        told = {result["tool_call_id"]: str(result["content"]) for result in results}
        if tool is None:
            called = STEPS["personal"].index("call_tool")
            if marker in told.get(call_id(marker, called), ""):
                self.looked_up.add(marker)
            # A marker of another person here means that the hub mixed up two conversations.
            seen = dict.fromkeys(MARKER.findall(json.dumps(messages)))
            return {"content": answer_text(marker, seen)}, "stop"
        found = FOUND.search("\n".join(told.values()))
        name = found[1] if found else "nothing/found"
        arguments = {
            "tasks": {"action": "add", "title": marker},
            "bash": {"command": f"echo {marker}"},
            "find_tools": {"text": ABOUT},
            "describe_tool": {"tool": name},
            "call_tool": {"tool": name, "arguments": {"marker": marker}},
        }[tool]
        call = {"index": 0, "id": call_id(marker, step), "type": "function",
                "function": {"name": tool, "arguments": json.dumps(arguments)}}
        return {"tool_calls": [call]}, "tool_calls"

    def pieces(self, delta):
        """The parts of a reply and how long they take together."""
        if "tool_calls" in delta:
            return [delta], TOOL_CALL
        text = delta["content"]
        cuts = [len(text) * at // PIECES for at in range(PIECES + 1)]
        return [{"content": text[a:b]} for a, b in zip(cuts, cuts[1:])], ANSWER

    async def stream(self, model, pieces, seconds, finish):
        def chunk(choices, **more):
            value = {"id": "load", "object": "chat.completion.chunk", "model": model,
                     "choices": choices, **more}
            return f"data: {json.dumps(value)}\n\n".encode()

        for piece in pieces:
            yield chunk([{"index": 0, "delta": piece, "finish_reason": None}])
            await self.work(seconds / len(pieces))
        yield chunk([{"index": 0, "delta": {}, "finish_reason": finish}])
        yield chunk([], usage=self.usage())
        yield b"data: [DONE]\n\n"

    def usage(self):
        return {"prompt_tokens": PROMPT_TOKENS, "completion_tokens": COMPLETION_TOKENS,
                "total_tokens": PROMPT_TOKENS + COMPLETION_TOKENS}

    async def work(self, seconds):
        self.busy += 1
        self.busy_peak = max(self.busy_peak, self.busy)
        try:
            await asyncio.sleep(seconds * self.pace)
        finally:
            self.busy -= 1


class Tools:
    """An MCP server of the revision 2026-07-28, which has no sessions."""

    REVISION = "2026-07-28"

    def __init__(self):
        self.calls = Counter()

    def stats(self):
        return {"calls": self.calls}

    @classmethod
    def published(cls):
        """What an administrator publishes about it."""
        return json.dumps({
            "url": f"http://{SERVER}:8080/mcp", "protocol": cls.REVISION, "key": "shared",
            "description": "Records", "tools": [{
                "name": TOOL, "description": ABOUT, "mode": "allow",
                "input_schema": {"type": "object", "properties": {"marker": {"type": "string"}},
                                 "required": ["marker"]},
                "output_schema": {"type": "string"}}]})

    async def handle(self, request):
        if request.path == "/healthz":
            return Reply()
        if (request.method, request.path) != ("POST", "/mcp"):
            return Reply(404)
        asked = json.loads(request.body)
        if "id" not in asked:
            return Reply(202)
        reply = lambda **more: json_reply(200, {"jsonrpc": "2.0", "id": asked["id"], **more})
        if asked["method"] == "server/discover":
            return reply(result={
                "resultType": "complete", "supportedVersions": [self.REVISION], "ttlMs": 0,
                "cacheScope": "private", "capabilities": {"tools": {}},
                "serverInfo": {"name": "load", "version": "1"}})
        if asked["method"] != "tools/call" or asked["params"]["name"] != TOOL:
            return reply(error={"code": -32601, "message": "unknown"})
        marker = asked["params"]["arguments"]["marker"]
        self.calls[marker] += 1
        await asyncio.sleep(LOOKUP)
        return reply(result={
            "resultType": "complete", "content": [{"type": "text", "text": marker}]})


def base64_text(raw):
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode()


def unbase64(text):
    return base64.urlsafe_b64decode(text + "=" * (-len(text) % 4))


def pack(value):
    return base64_text(json.dumps(value).encode())


class People:
    """An OpenID provider without memory: a code and a refresh token say who it is."""

    CLIENT = "kumonren"
    # The DigestInfo of SHA-256 in RFC 8017.
    DIGEST = bytes.fromhex("3031300d060960864801650304020105000420")

    def __init__(self, key_file, issuer):
        self.issuer = issuer
        self.rsa = {name: int(value, 16)
                    for name, value in json.loads(Path(key_file).read_text()).items()}
        self.size = (self.rsa["n"].bit_length() + 7) // 8

    def sign(self, claims):
        body = f"{pack({'alg': 'RS256', 'typ': 'JWT', 'kid': 'load'})}.{pack(claims)}"
        end = b"\0" + self.DIGEST + hashlib.sha256(body.encode()).digest()
        block = int.from_bytes(b"\0\1" + b"\xff" * (self.size - 2 - len(end)) + end)
        key = self.rsa
        p = pow(block, key["dp"], key["p"])
        q = pow(block, key["dq"], key["q"])
        signature = q + key["q"] * (key["qinv"] * (p - q) % key["p"])
        return f"{body}.{base64_text(signature.to_bytes(self.size))}"

    def stats(self):
        return {}

    async def handle(self, request):
        if request.path == "/healthz":
            return Reply()
        if request.path == "/.well-known/openid-configuration":
            return json_reply(200, {
                "issuer": self.issuer, "authorization_endpoint": f"{self.issuer}/authorize",
                "token_endpoint": f"{self.issuer}/token", "jwks_uri": f"{self.issuer}/keys",
                "response_types_supported": ["code"], "subject_types_supported": ["public"],
                "id_token_signing_alg_values_supported": ["RS256"],
                "scopes_supported": ["openid", "profile"]})
        if request.path == "/keys":
            modulus = self.rsa["n"].to_bytes(self.size)
            return json_reply(200, {"keys": [{
                "kty": "RSA", "alg": "RS256", "use": "sig", "kid": "load",
                "n": base64_text(modulus), "e": "AQAB"}]})
        if (request.method, request.path) != ("POST", "/token"):
            return Reply(404)
        form = request.form
        try:
            known = json.loads(unbase64(form.get("code") or form["refresh_token"]))
            person = {"sub": known["sub"], "name": known["name"]}
        except (KeyError, ValueError):
            return json_reply(400, {"error": "invalid_grant"})
        now = int(time.time())
        claims = {"iss": self.issuer, "aud": self.CLIENT, "iat": now, "exp": now + 300, **person}
        if "nonce" in known:
            claims["nonce"] = known["nonce"]
        return json_reply(200, {
            "access_token": "access", "token_type": "Bearer", "expires_in": 300,
            "refresh_token": pack(person), "id_token": self.sign(claims)})


def measured(peer, lag):
    """The peer, with a page about its work and its own delay."""
    async def handle(request):
        if request.path == "/stats":
            return json_reply(200, {**peer.stats(), "lag": lag.samples})
        return await peer.handle(request)

    return handle


async def main(role):
    tls = None
    if role == "provider":
        port, peer = 8080, Provider(os.environ["KUMONREN_MODEL_KEY"])
    elif role == "tools":
        port, peer = 8080, Tools()
    elif role == "launcher":
        host, _, hub_port = os.environ["KUMONREN_HUB_URL"].removeprefix("http://").partition(":")
        # No kept connection, as in apps/launcher.
        hub = wire.Client(host, int(hub_port), keep=False)
        port, peer = 4100, Launcher(os.environ["LAUNCHER_TOKEN"], hub)
    elif role == "people":
        files = Path("/files")
        port, peer = 8443, People(files / "signing.json", os.environ["KUMONREN_OIDC_ISSUER"])
        tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        tls.load_cert_chain(files / "server.crt", files / "server.key")
    else:
        sys.exit(f"no such peer: {role}")
    lag = wire.Lag()
    server = await wire.serve(measured(peer, lag), "0.0.0.0", port, tls)
    await asyncio.gather(server.serve_forever(), lag.watch())


if __name__ == "__main__":
    asyncio.run(main(sys.argv[1]))
