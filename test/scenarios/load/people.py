"""What the synthetic people and the readers of the API do, and what they see.

The load is open: everything has its moment by a schedule that does not wait for answers,
and a time is measured from that moment. Each question has a marker, and the model repeats
all the markers it was given."""

import asyncio
import json
import random
import secrets
import time
import urllib.parse
from collections import Counter

import peers
import stack as stacks
import wire
from company import Person, Turn, team_of
from conversation import answer_of, snapshot
from judge import BOARDS, ONE_TURN, STOPS
from memory import Memories
from record import ABOVE, PRIVATE, Record, pause
from streams import compare, follow


class Crowd(Record):
    def __init__(self, hub, profile, token, old):
        super().__init__(hub)
        self.profile = profile
        self.api = {"authorization": f"Bearer {token}"}
        numbers = random.sample(range(1, profile.registered + 1), profile.online)
        self.people = [
            Person(number, old[number], team=team_of(profile, number)) for number in numbers]
        self.online = []
        self.turns = []
        self.rate = 0
        self.skipped = Counter()  # Turns not asked, by phase.
        self.stopping = 0  # Stops that are on their way or done.
        self.memories = Memories(self)
        self.enter("sign-in", 0)

    # The course of the run.

    def enter(self, phase, rate):
        self.phase, self.rate = phase, rate
        self.phases[phase] = time.time()

    def begin(self):
        for person in self.online:
            self.spawn(self.browse(person))
        self.spawn(self.arrivals())
        self.spawn(self.probes())
        self.spawn(self.boards())
        self.spawn(self.memories.write())

    def open_turns(self):
        return sum(turn.state == "open" for turn in self.turns)

    # People in a browser.

    async def sign_in(self):
        began = self.now()

        async def arrive(person, due):
            await self.wait(due)
            await self.enter_hub(person)

        await asyncio.gather(*(
            arrive(person, began + number / self.profile.sign_ins)
            for number, person in enumerate(self.people)))
        stacks.check(self.online, f"nobody could sign in: {self.error_samples}")

    async def enter_hub(self, person):
        way = await self.call("page", "GET", "/api/v1/sign-in", self.now(), {})
        if not way:
            return
        company = json.loads(way.text)
        if (company.get("kind"), company.get("path")) != ("company", "/login/company?to=app"):
            return self.broken(PRIVATE, "the hub did not offer company sign-in")
        answer = await self.call("page", "GET", company["path"], self.now(), {}, wanted=(303,))
        if not answer:
            return
        asked = dict(urllib.parse.parse_qsl(
            urllib.parse.urlsplit(answer.header("location")).query))
        attempt = "; ".join("=".join(cookie) for cookie in answer.cookies())
        code = peers.pack({"sub": f"person-{person.number}", "nonce": asked["nonce"],
                           "name": f"Person {person.number}"})
        query = urllib.parse.urlencode({"state": asked["state"], "code": code})
        answer = await self.call("return from sign-in", "GET", f"/auth/callback?{query}",
                                 self.now(), {"cookie": attempt}, wanted=(303,))
        if not answer:
            return
        landing = answer.header("location")
        cookies = dict(answer.cookies())
        if landing not in ("/app/", "/app/accounts") or not cookies.get("__Host-kumonren"):
            return self.broken(PRIVATE, f"no browser session for person {person.number}")
        person.cookie = "; ".join("=".join(pair) for pair in cookies.items())
        if not await self.shell(person, landing) or not await self.identity(person):
            return
        if landing == "/app/accounts":
            # The one MCP server uses a shared key. No person should be sent to its provider.
            step = await self.call("page", "POST", "/api/v1/login/accounts", self.now(),
                                   person.write_headers)
            if not step:
                return
            if json.loads(step.text) != {"address": "/app/"}:
                return self.broken(PRIVATE, "the shared MCP server requested an account")
            person.cookie = "__Host-kumonren=" + cookies["__Host-kumonren"]
            if not await self.shell(person, "/app/"):
                return
        self.online.append(person)

    async def shell(self, person, path):
        answer = await self.call("app shell", "GET", path, self.now(), {"cookie": person.cookie})
        if not answer:
            return False
        self.scan(answer.text, set(), path)
        if not (answer.header("content-type") or "").startswith("text/html") or (
                "/app/_nuxt/" not in answer.text):
            self.broken("the web app loads", f"{path} did not give the app shell")
            return False
        return True

    async def identity(self, person):
        answer = await self.call("identity", "GET", "/api/v1/me", self.now(),
                                 {"cookie": person.cookie})
        if not answer:
            return False
        self.scan(answer.text, set(), "/api/v1/me")
        me = json.loads(answer.text)
        key = me.get("form_key")
        if (me.get("person") != {"id": person.id, "name": f"Person {person.number}"}
                or not isinstance(key, str) or not key or person.form_key not in ("", key)):
            self.broken(PRIVATE, f"wrong identity or form key for person {person.number}")
            return False
        person.form_key = key
        return True

    async def look(self, person, name, due):
        """One scheduled page sample, through the shell and all the way to its data."""
        phase = self.phase
        try:
            path = f"/app/c/{name}" if name else "/app/"
            if not await self.shell(person, path) or not await self.identity(person):
                return
            headers = {"cookie": person.cookie}
            if name:
                await self.read(name, person.talks.get(name), headers)
            else:
                answer = await self.call("agents", "GET", "/api/v1/agents", self.now(), headers)
                if answer:
                    self.scan(answer.text, set(), "/api/v1/agents")
                    if json.loads(answer.text)["teams"] != [person.team]:
                        self.broken(PRIVATE, f"wrong teams for person {person.number}")
        finally:
            self.samples[phase, "page"].append(self.now() - due)

    async def browse(self, person):
        due = self.now() + random.uniform(0, self.profile.page_every)
        while True:
            await self.wait(due)
            names = [*person.talks, *person.old]
            name = random.choice(names) if names and random.random() < 0.5 else None
            self.spawn(self.look(person, name, due))
            due += self.profile.page_every

    async def probes(self):
        """Every ten seconds somebody asks for what is not theirs."""
        while True:
            await asyncio.sleep(10)
            await self.probe()

    async def probe(self):
        owners = [person for person in self.online if person.talks]
        if not owners:
            return
        owner = random.choice(owners)
        other = random.choice([person for person in self.online if person is not owner])
        name = random.choice(list(owner.talks))
        self.checks["asked for a foreign conversation"] += 1
        await self.refusal(f"/api/v1/sessions/{name}", {"cookie": other.cookie})
        known = [turn for turn in self.turns if turn.kind == "personal" and turn.turn_id]
        if known:
            turn = random.choice(known)
            other = random.choice([person for person in self.online if person.id != turn.person])
            for headers in (self.api, {"cookie": other.cookie}):
                self.checks["asked for foreign events"] += 1
                await self.refusal(f"/api/v1/turns/{turn.turn_id}/events", headers)

    async def boards(self):
        """Every two seconds somebody opens their board."""
        due = self.now()
        while True:
            due += 2
            await self.wait(due)
            self.spawn(self.board(random.choice(self.online), due))

    async def board(self, person, due):
        path = "/api/v1/board"
        answer = await self.call("page", "GET", path, due, {"cookie": person.cookie})
        if not answer:
            return
        self.checks["read boards"] += 1
        self.scan(answer.text, person.markers, path)
        tasks = json.loads(answer.text)["tasks"]
        titles = {task["title"] for task in tasks}
        if foreign := titles - person.markers:
            self.broken(PRIVATE, f"the board of person {person.number} has "
                                 f"{', '.join(sorted(foreign))}")
        if len(titles) != len(tasks) or any(task["status"] != "ready" for task in tasks):
            self.broken(BOARDS, f"duplicate or non-ready task for person {person.number}")

    async def refusal(self, path, headers):
        """Not through `call`: whatever else it gives, 200 is a leak and no mere error."""
        phase = self.phase
        self.requests[phase] += 1
        try:
            async with self.hub.stream(path, headers) as (status, _):
                pass
        except wire.FAILURES as error:
            return self.fail(phase, f"refusal: {type(error).__name__} {error}")
        if status == 200:
            self.broken(PRIVATE, f"{path} was given")
        elif status == 503 and phase in ABOVE:
            self.refused[phase] += 1
        elif status != 404:
            self.fail(phase, f"refusal: {status}")

    # Turns.

    async def arrivals(self):
        due, number = self.now(), 0
        while True:
            if not self.rate:
                await asyncio.sleep(0.5)
                due = self.now()
                continue
            await self.wait(due)
            if self.rate:
                number += 1
                self.spawn(self.personal(due) if number % 2 else self.team(due))
                due += 1 / self.rate

    async def accept(self, turn, due, path, headers, body):
        """Sends a message until it is taken, always with the same key."""
        self.turns.append(turn)
        first = due
        while True:
            turn.tries += 1
            answer = await self.call("message", "POST", path, due, headers, body, (202,), turn.kind)
            if answer:
                turn.accepted = True
                self.samples[turn.phase, "message, with its retries"].append(self.now() - first)
                break
            await pause(turn.tries)
            due = self.now()
        receipt = json.loads(answer.text)
        if (type(receipt["sequence"]) is not int or receipt["sequence"] != turn.sequence
                or not isinstance(receipt["replayed"], bool) or (turn.tries == 1 and receipt["replayed"])):
            self.broken(ONE_TURN, f"unexpected receipt for {turn.marker}: {receipt}")
        if turn.kind == "team" and random.random() < 0.05:
            self.checks["message sent twice"] += 1
            again = await self.insist("message", "POST", path, self.now(), headers, body,
                                      (202,), turn.kind)
            if json.loads(again.text) != {**receipt, "replayed": True}:
                self.broken(ONE_TURN, f"{turn.marker} sent again gives {again.text}")

    async def personal(self, due):
        free = [person for person in self.online if not person.busy]
        if not free:
            self.skipped[self.phase] += 1
            return
        person = random.choice(free)
        person.busy = True
        try:
            name = (random.choice(list(person.talks)) if person.talks and random.random() < 0.5
                    else secrets.token_hex(16))
            history = person.talks.get(name, [])
            turn = Turn("personal", self.phase, person.id, name,
                        {earlier.marker for earlier in history}, sequence=len(history) + 1)
            turn.earlier.add(turn.marker)
            history.append(turn)
            person.markers.add(turn.marker)
            self.checks["asked through the API by cookie"] += 1
            await self.send(turn, due, person.write_headers)
            person.talks[name] = history
            if self.takes_stop():
                self.spawn(self.stop(person, turn, wanted=True))
            elif random.random() < 0.02:
                self.spawn(self.stop(person, turn))
            tabs = 2 if random.random() < 0.25 else 1
            await self.watch(turn, history, {"cookie": person.cookie}, tabs)
        finally:
            person.busy = False

    def takes_stop(self):
        """The first turns of the steady phase are stopped, as many as the profile says."""
        if self.phase != "steady" or self.stopping >= self.profile.stops:
            return False
        self.stopping += 1
        return True

    async def stop(self, person, turn, wanted=False):
        await asyncio.sleep(1 if wanted else random.uniform(1, 6))
        history = person.talks[turn.name]
        if history[-1] is not turn or turn.state != "open":
            self.stopping -= wanted
            return
        found = await self.read(turn.name, history, {"cookie": person.cookie}, turn)
        if not found or found["state"] not in ("running", "waiting"):
            self.stopping -= wanted
            return
        self.checks["stopped by a person"] += 1
        path = f"/api/v1/sessions/{turn.name}/turns/{turn.turn_id}/stop"
        answer = await self.insist("stop", "POST", path, self.now(), person.write_headers,
                                   wanted=(200, 409), of=turn.kind)
        body = json.loads(answer.text)
        if answer.status == 409 and body == {"error": "turn_finished"}:
            self.stopping -= wanted  # The next turn takes its place.
        elif answer.status != 200 or body.get("state") not in ("stopping", "stopped"):
            return self.broken(STOPS, f"{turn.marker}: unexpected stop response {answer.status} {body}")
        # Even a conflict must agree with the database: the turn had already ended.
        turn.stop_answered_at = time.time()

    async def team(self, due):
        """A member asks the agent of their team, also while a personal turn of theirs runs."""
        person = random.choice(self.online)
        turn = Turn("team", self.phase, person.id, secrets.token_hex(16), set(), team=person.team)
        turn.earlier.add(turn.marker)
        await self.send(turn, due, person.write_headers)
        await self.watch(turn, [turn], {"cookie": person.cookie}, self.profile.readers)

    async def send(self, turn, due, auth):
        headers = {**auth, "idempotency-key": turn.key, "content-type": "application/json"}
        await self.accept(turn, due, session(turn.name, turn.team) + "/messages", headers,
                          json.dumps({"text": turn.question}))

    async def read(self, name, history, headers, turn=None, *, insist=False):
        """The snapshot at a page visit, before a stop or on either side of the live stream."""
        accepted = len(history) - int(not history[-1].accepted) if history else 0
        ended = accepted - int(bool(accepted) and history[accepted - 1].state == "open")
        send = self.insist if insist else self.call
        answer = await send("page" if turn else "conversation", "GET",
                            session(name, turn.team if turn else ""), self.now(), headers,
                            of=turn and turn.kind)
        if answer:
            return snapshot(self, answer, name, history, accepted, ended)

    async def watch(self, turn, history, headers, readers):
        if not await self.read(turn.name, history, headers, turn, insist=True):
            return
        cut = random.randint(2, 6) if random.random() < 0.05 else None
        heard = await asyncio.gather(*(
            follow(self, turn, headers, cut if number == 0 else None)
            for number in range(readers)))
        ended = await self.read(turn.name, history, headers, turn, insist=True)
        if ended:
            turn.state, turn.answer = ended["state"], answer_of(ended)
            compare(self, turn, heard)


def session(name, team):
    prefix = f"/api/v1/teams/{team}" if team else "/api/v1"
    return f"{prefix}/sessions/{name}"
