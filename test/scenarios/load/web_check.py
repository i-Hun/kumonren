"""The load runner against the web client's contract, without a database or sockets."""

import asyncio
import hashlib
import json
import urllib.parse
from contextlib import asynccontextmanager
from unittest.mock import patch

import peers
import wire
from company import PROFILES, TURNS_OF_SESSION, Person, old_names
from judge import BOARDS, ONE_TURN, STOPS
from memory import MEMORY, Memo
from people import Crowd
from record import PRIVATE
from script import MARKER, answer_text
from stack import check, same

COOKIE = "__Host-kumonren=session"
WRITE = {"cookie": COOKIE, "x-form-key": "form"}


def reply(status, value=None, *headers):
    return wire.Answer(status, list(headers), json.dumps(value).encode())


class Hub:
    def __init__(self, landing="/app/accounts"):
        self.landing = landing
        self.person = Person(1, ["old-1"], team="t-1")
        self.me = {"person": {"id": self.person.id, "name": "Person 1"}, "form_key": "form"}
        self.shells = []
        self.sessions = {}
        self.routes = []
        self.keys = {}
        self.board = []
        self.records = []
        self.stop = asyncio.Event()
        self.wait_for_stop = False
        self.stop_reply = reply(200, {"state": "stopping"})
        self.foreign = []
        self.leak = False
        self.crowd = Crowd(self, PROFILES["short"], "token", old_names(PROFILES["short"]))

    async def request(self, method, path, headers, body):
        self.routes.append((method, path))
        if path == "/":
            return reply(303, None, ("location", "/app/"))
        if path == "/api/v1/sign-in":
            return reply(200, {"kind": "company", "path": "/login/company?to=app",
                               "terminal_path": "/login/company?to=terminal"})
        if path == "/login/company?to=app":
            return reply(303, None, ("location", "https://people.test:8443/authorize?state=s&nonce=n"),
                         ("set-cookie", "__Host-kumonren_attempt=attempt; Secure"))
        if path.startswith("/auth/callback?"):
            same(headers["cookie"], "__Host-kumonren_attempt=attempt", "attempt cookie")
            query = dict(urllib.parse.parse_qsl(urllib.parse.urlsplit(path).query))
            same(query["state"], "s", "returned state")
            same(json.loads(peers.unbase64(query["code"])),
                 {"sub": "person-1", "name": "Person 1", "nonce": "n"}, "returned person")
            cookies = [("set-cookie", COOKIE + "; Secure"),
                       ("set-cookie", "__Host-kumonren_attempt=; Max-Age=0")]
            if self.landing == "/app/accounts":
                cookies.append(("set-cookie", "__Host-kumonren_accounts=next; Secure"))
            return reply(303, None, ("location", self.landing), *cookies)
        if path.startswith("/app/"):
            self.shells.append(path)
            return wire.Answer(200, [("content-type", "text/html; charset=utf-8")],
                               b'<html><div id="__nuxt"></div><script src="/app/_nuxt/a.js"></script></html>')
        if path == "/api/v1/me":
            check(COOKIE in headers["cookie"], "missing browser session")
            return reply(200, self.me)
        if path == "/api/v1/login/accounts":
            same((method, headers["x-form-key"], set(headers["cookie"].split("; "))),
                 ("POST", "form", {COOKIE, "__Host-kumonren_accounts=next"}), "account step")
            return reply(200, {"address": "/app/"}, ("set-cookie", "__Host-kumonren_accounts=; Max-Age=0"))
        if path == "/api/v1/agents":
            same(headers, {"cookie": COOKIE}, "agent list")
            return reply(200, {"teams": ["t-1"], "company_sign_in": True})
        if method == "POST" and path in ("/api/v1/memories", "/api/v1/memories/own/share"):
            own = path == "/api/v1/memories"
            expected = WRITE | ({"idempotency-key": "k"} if own else {})
            same(headers, expected | {"content-type": "application/json"}, "memory credentials")
            same(json.loads(body), {"text": "note"} if own else {"team": "t-1"}, "memory body")
            key = "own" if own else "copy"
            replayed = key in self.keys
            self.keys[key] = True
            return reply(200, {"id": key, "replayed": replayed})
        if path in ("/api/v1/memories", "/api/v1/teams/t-1/memories"):
            same(headers, {"cookie": COOKIE}, "memory reader")
            return reply(200, {"memories": self.records})
        if path == "/api/v1/board":
            same(headers, {"cookie": COOKIE}, "personal board")
            return reply(200, {"tasks": self.board})
        check(path.startswith(("/api/v1/sessions/", "/api/v1/teams/t-1/sessions/")),
              f"unexpected {path}")
        if path.endswith("/messages"):
            same((method, headers), ("POST", WRITE | {"content-type": "application/json",
                 "idempotency-key": headers["idempotency-key"]}), "message credentials")
            key, text = headers["idempotency-key"], json.loads(body)["text"]
            if key in self.keys:
                number, original = self.keys[key]
                same(text, original, "same message on replay")
                return reply(202, {"sequence": number, "replayed": True})
            messages = self.sessions.setdefault(path.removesuffix("/messages"), [])
            number = len(messages) + 1
            self.keys[key] = number, text
            messages.append({"sequence": number, "text": text, "correction_read": None,
                             "turn": {"turn_id": str(len(self.keys)), "state": "running"}})
            return reply(202, {"sequence": number, "replayed": False})
        if path.endswith("/stop"):
            same((method, headers, body), ("POST", WRITE, b""), "stop credentials")
            session, _, tail = path.partition("/turns/")
            turn = self.sessions[session][-1]["turn"]
            same(tail, turn["turn_id"] + "/stop", "stop the current turn")
            self.stop.set()
            return self.stop_reply
        same((method, headers), ("GET", {"cookie": COOKIE}), "history reader")
        return reply(200, {"session_id": path.split("/")[-1], "messages": self.sessions[path]})

    @asynccontextmanager
    async def stream(self, path, headers):
        if headers.get("cookie") == "stranger" or (
                headers.get("authorization") and path in {
                    "/api/v1/turns/1/events", "/api/v1/turns/2/events"}):
            self.foreign.append(path)
            yield (200 if self.leak else 404), None
            return
        same(headers, {"cookie": COOKIE, "accept": "text/event-stream"}, "live reader")
        messages = list(self.sessions.values())[-1]
        last = messages[-1]
        turn = last["turn"]
        same(path, f"/api/v1/turns/{turn['turn_id']}/events", "stream of this question")

        async def events():
            def event(n, kind, **fields):
                return str(n), json.dumps({"sequence": n, "kind": kind, "turn_id": turn["turn_id"],
                                           "created_at": "2026-01-01T00:00:00Z", **fields})
            yield event(1, "turn.opened", facts={"message_sequence": last["sequence"]})
            if self.wait_for_stop:
                await self.stop.wait()
                turn["state"] = "stopped"
                yield event(2, "turn.stopped", facts={})
            else:
                markers = [MARKER.search(message["text"])[0] for message in messages]
                text = answer_text(markers[-1], markers)
                yield event(2, "reply.text", text=text, facts={"request_id": "r", "text_part": 1})
                turn.update(state="done", answer=json.dumps({"text": text}))
                yield event(3, "turn.done", facts={})
        yield 200, events()


async def check_web():
    for landing in ("/app/", "/app/accounts"):
        hub = Hub(landing)
        crowd, person = hub.crowd, hub.person
        await crowd.enter_hub(person)
        same((crowd.online, person.cookie), ([person], COOKIE), "signed in through the app")
        check(landing in hub.shells and "/app/" in hub.shells, "the sign-in shell was not loaded")
        same(crowd.errors.total(), 0, "no failed sign-in requests")
        same(len(crowd.samples["sign-in", "return from sign-in"]), 1, "timed callback")
    for field, value in (("id", "other"), ("name", "Person 2"), ("form_key", None)):
        wrong = Hub()
        (wrong.me if field == "form_key" else wrong.me["person"])[field] = value
        await wrong.crowd.enter_hub(wrong.person)
        same(wrong.crowd.online, [], f"no session with wrong {field}")
        check(wrong.crowd.wrong[PRIVATE], f"wrong {field} did not fail the run")
    crowd.enter("steady", 0)
    await crowd.look(person, None, crowd.now())
    same(len(crowd.samples["steady", "page"]), 1, "one page including identity and agent list")
    with patch("people.random.random", return_value=0.1):
        hub.wait_for_stop = True
        await asyncio.wait_for(crowd.personal(crowd.now()), 3)
        same(crowd.turns[0].state, "stopped", "stop while reading the live stream")
        same(len(crowd.samples["steady", "stop"]), 1, "timed stop")
        hub.wait_for_stop = False
        crowd.stopping = crowd.profile.stops
        await crowd.personal(crowd.now())
        with patch("people.random.random", side_effect=[0.01, 0.1]):
            await crowd.team(crowd.now())
    same(crowd.checks["message sent twice"], 1, "replaying a team question")
    same([turn.state for turn in crowd.turns], ["stopped", "done", "done"], "terminal reads")
    same(crowd.checks["compared streams"], 4 + crowd.profile.readers, "every tab and reader")
    same(crowd.streams["team: people"], crowd.profile.readers, "team readers")
    first, second, third = crowd.turns
    same((third.kind, third.person, third.team), ("team", person.id, "t-1"), "a member asks")
    team = f"/api/v1/teams/t-1/sessions/{third.name}"
    same([route for route in hub.routes if third.name in route[1]],
         [("POST", team + "/messages")] * 2 + [("GET", team)] * 2,
         "a team question and its reads go to the team")
    same(first.name, second.name, "a follow-up")
    path = f"/api/v1/sessions/{first.name}"
    await crowd.look(person, first.name, crowd.now())
    check(f"/app/c/{first.name}" in hub.shells, "the conversation shell was not loaded")
    hub.board = [{"title": second.marker, "status": "ready", "parts": [], "body": "", "id": "a"}]
    await crowd.board(person, crowd.now())
    same((dict(crowd.wrong), crowd.errors.total()), ({}, 0), "valid web traffic")
    await check_stops(hub, second)
    await check_seeded(hub)
    await check_memory(hub)
    hub.board *= 2
    await crowd.board(person, crowd.now())
    check(crowd.wrong[BOARDS], "duplicate task undetected")
    history = hub.sessions[path]
    for bad in (history[1:], history * 2, history[::-1],
                [history[0], {**history[1], "turn": history[0]["turn"]}]):
        crowd.wrong.clear()
        hub.sessions[path] = bad
        await crowd.look(person, first.name, crowd.now())
        check(crowd.wrong[ONE_TURN], "broken history undetected")
    hub.sessions[path] = history
    crowd.wrong.clear()
    history[1]["turn"]["answer"] = json.dumps({"text": "cut"})
    await crowd.look(person, first.name, crowd.now())
    check(any(crowd.wrong.values()), "changed earlier answer undetected")
    crowd.wrong.clear()
    crowd.online.append(Person(2, [], cookie="stranger"))
    await crowd.probe()
    check(path in hub.foreign, "foreign conversation was not probed through the API")
    same(len(hub.foreign), 3, "foreign history and events by browser and token")
    same((crowd.errors.total(), dict(crowd.wrong)), (0, {}), "foreign access refused")
    hub.leak = True
    await crowd.probe()
    check(crowd.wrong[PRIVATE], "foreign access undetected")
    await crowd.end()


async def check_stops(hub, turn):
    crowd = hub.crowd
    shown = hub.sessions[f"/api/v1/sessions/{turn.name}"][-1]["turn"]
    for status, body, broken in ((200, {"state": "stopped"}, False),
                                 (409, {"error": "turn_finished"}, False),
                                 (409, {"error": "turn_refused"}, True),
                                 (200, {"state": "running"}, True)):
        turn.state, shown["state"] = "open", "waiting"
        hub.stop_reply = reply(status, body)
        with patch("people.asyncio.sleep"):
            await crowd.stop(hub.person, turn)
        same(bool(crowd.wrong[STOPS]), broken, f"stop of a waiting turn: {body}")
        crowd.wrong.clear()
    turn.state = shown["state"] = "done"


async def check_seeded(hub):
    crowd, person = hub.crowd, hub.person
    messages = [{"sequence": at, "text": f"An old question {at}.",
                 "turn": {"turn_id": hashlib.md5(f"old-turn-1-{at}".encode()).hexdigest(),
                          "state": "done", "answer": '{"text":"An old answer."}'}}
                for at in range(1, TURNS_OF_SESSION + 1)]
    hub.sessions["/api/v1/sessions/old-1"] = messages
    await crowd.look(person, "old-1", crowd.now())
    same(dict(crowd.wrong), {}, "seeded history")
    messages[0]["turn"]["turn_id"] = "another"
    await crowd.look(person, "old-1", crowd.now())
    check(crowd.wrong[PRIVATE], "old turn of another person undetected")
    crowd.wrong.clear()


async def check_memory(hub):
    crowd, person = hub.crowd, hub.person
    memories = crowd.memories
    memo = Memo("memo-" + "a" * 16, person.id, person.number, person.team, shares=True)
    memories.memos[memo.marker] = memo
    with patch("memory.random.random", return_value=0.1):
        memo.id = await memories.twice(person, "/api/v1/memories", {"text": "note"}, crowd.now(), "k")
        memo.copy = await memories.twice(person, "/api/v1/memories/own/share", {"team": "t-1"},
                                        crowd.now())
    same((memo.id, memo.copy), ("own", "copy"), "distinct shared copy")
    origin = {"kind": "person", "author": memo.author}
    hub.records = [{"id": memo.id, "text": memo.text, "origin": origin}]
    await memories.read(person, "/api/v1/memories", lambda m: (True, m.id))
    shared = {"kind": "shared", "author": memo.author, "source_id": memo.id}
    hub.records = [{"id": memo.copy, "text": memo.text, "origin": shared}]
    path = "/api/v1/teams/t-1/memories"
    await memories.read(person, path, lambda m: (True, m.copy))
    same(dict(crowd.wrong), {}, "own and shared memory, each retried")
    shared["source_id"] = "another"
    await memories.read(person, path, lambda m: (True, m.copy))
    check(crowd.wrong[MEMORY], "wrong source of a shared record undetected")
    crowd.wrong.clear()
