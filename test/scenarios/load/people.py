"""What the synthetic people and the readers of the API do, and what they see.

The load is open: everything has its moment by a schedule that does not wait for answers,
and a time is measured from that moment. A page of somebody else shows by its markers:
each question has its own, and the model repeats every one that it was given."""

import asyncio
import html
import json
import random
import re
import secrets
import time
import urllib.parse
from collections import Counter

import peers
import stack as stacks
import wire
from company import TEAM, Person, Turn, shown, team_of
from memory import Memories
from record import ABOVE, PRIVATE, Record, pause
from streams import compare, follow

ONE_TURN = "each accepted message has one turn"
FORM = "application/x-www-form-urlencoded"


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
        answer = await self.call("page", "GET", "/login/company", self.now(), {}, wanted=(303,))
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
        person.cookie = "; ".join("=".join(cookie) for cookie in answer.cookies())
        if page := await self.look(person, None, self.now()):
            person.csrf = re.search(r'name="csrf"[^>]*value="([^"]*)"', page)[1]
            self.online.append(person)

    async def look(self, person, name, due, of=None):
        """One page of a person: a conversation or the first page."""
        path = f"/session/{name}" if name else "/"
        answer = await self.call("page", "GET", path, due, {"cookie": person.cookie}, of=of)
        if not answer:
            return None
        allowed = person.talks.get(name, set()) if name else set()
        self.scan(answer.text, allowed, f"{path} of person {person.number}")
        if f"Signed in as Person {person.number} " not in answer.text:
            self.broken(PRIVATE, f"{path} is not the page of person {person.number}")
        return answer.text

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
            owners = [person for person in self.online if person.talks]
            if not owners:
                continue
            owner = random.choice(owners)
            other = random.choice([person for person in self.online if person is not owner])
            name = random.choice(list(owner.talks))
            self.checks["asked for a foreign conversation"] += 1
            await self.refusal(f"/session/{name}", {"cookie": other.cookie})
            known = [turn for turn in self.turns if turn.kind == "personal" and turn.turn_id]
            if known:
                turn = random.choice(known)
                other = random.choice(
                    [person for person in self.online if person.id != turn.person])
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
        titles = {task["title"] for task in json.loads(answer.text)["tasks"]}
        if foreign := titles - person.markers:
            self.broken(PRIVATE, f"the board of person {person.number} has "
                                 f"{', '.join(sorted(foreign))}")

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
                # Every second one is of a person, and half of those come from the form.
                self.spawn(self.personal(due, by_form=number % 4 == 1) if number % 2
                           else self.team(due))
                due += 1 / self.rate

    async def accept(self, turn, due, path, headers, body, wanted):
        """Sends a message until it is taken, always with the same key."""
        self.turns.append(turn)
        first = due
        while True:
            turn.tries += 1
            answer = await self.call("message", "POST", path, due, headers, body, (wanted,),
                                     turn.kind)
            if answer:
                turn.accepted = True
                self.samples[turn.phase, "message, with its retries"].append(self.now() - first)
                return answer
            await pause(turn.tries)
            due = self.now()

    async def personal(self, due, by_form):
        free = [person for person in self.online if not person.busy]
        if not free:
            self.skipped[self.phase] += 1
            return
        person = random.choice(free)
        person.busy = True
        name = secrets.token_hex(32).upper()
        if person.talks and random.random() < 0.5:
            name = random.choice(list(person.talks))
        markers = person.talks.get(name, set())
        turn = Turn("personal", self.phase, person.id, name, markers)
        markers.add(turn.marker)
        person.markers.add(turn.marker)
        cookie = {"cookie": person.cookie}
        path = f"/api/v1/sessions/{name}"
        if by_form:
            self.checks["asked by the form"] += 1
            form = urllib.parse.urlencode(
                {"csrf": person.csrf, "id": name, "key": turn.key, "question": turn.question})
            answer = await self.accept(
                turn, due, "/ask", {**cookie, "content-type": FORM}, form, 303)
            stacks.same(answer.header("location"), f"/session/{name}", "where a question leads")
        else:
            self.checks["asked through the API by cookie"] += 1
            await self.accept(turn, due, f"{path}/messages", {
                **cookie, "x-form-key": person.csrf, "idempotency-key": turn.key,
                "content-type": "application/json"}, json.dumps({"text": turn.question}), 202)
        person.talks[name] = markers
        if self.takes_stop():
            self.spawn(self.stop(person, turn, wanted=True))
        elif random.random() < 0.02:
            self.spawn(self.stop(person, turn))
        if found := await self.read(turn, path, cookie):
            turn.turn_id = found["turn_id"]
            tabs = 2 if random.random() < 0.25 else 1
            heard = await self.listen(turn, cookie, tabs)
            tries = 0
            while not (page := await self.look(person, name, self.now(), turn.kind)):
                tries += 1
                await pause(tries)
            turn.state, _ = shown(page, turn.marker)
            compare(self, turn, heard, lambda text: f"<pre>{text}</pre>" in html.unescape(page))
        person.busy = False

    def takes_stop(self):
        """The first turns of the steady phase are stopped, as many as the profile says."""
        if self.phase != "steady" or self.stopping >= self.profile.stops:
            return False
        self.stopping += 1
        return True

    async def stop(self, person, turn, wanted=False):
        # A wanted one soon, long before the turn can be over.
        await asyncio.sleep(1 if wanted else random.uniform(1, 6))
        page = await self.look(person, turn.name, self.now(), turn.kind)
        state, turn_id = shown(page or "", turn.marker)
        if state != "open" or not turn_id:
            self.stopping -= wanted  # The next turn takes its place.
            return
        self.checks["stopped by a person"] += 1
        await self.insist(
            "stop", "POST", f"/session/{turn.name}/turns/{turn_id}/stop", self.now(),
            {"cookie": person.cookie, "content-type": FORM},
            urllib.parse.urlencode({"csrf": person.csrf}), (303,), turn.kind)
        turn.stop_answered_at = time.time()

    async def team(self, due):
        turn = Turn("team", self.phase, "local", secrets.token_hex(16), set())
        turn.earlier.add(turn.marker)
        path = f"/api/v1/teams/{TEAM}/sessions/{turn.name}"
        headers = {**self.api, "idempotency-key": turn.key, "content-type": "application/json"}
        body = json.dumps({"text": turn.question})
        answer = await self.accept(turn, due, f"{path}/messages", headers, body, 202)
        receipt = json.loads(answer.text)
        # After a lost answer the first message may be there already.
        if turn.tries == 1 and receipt["replayed"]:
            self.broken(ONE_TURN, f"{turn.marker} was there before")
        if random.random() < 0.05:
            self.checks["message sent twice"] += 1
            again = await self.insist("message", "POST", f"{path}/messages", self.now(),
                                      headers, body, (202,), turn.kind)
            if json.loads(again.text) != {**receipt, "replayed": True}:
                self.broken(ONE_TURN,
                            f"{turn.marker} sent again gives {again.text}")
        if not (found := await self.read(turn, path, self.api)):
            return
        turn.turn_id = found["turn_id"]
        heard = await self.listen(turn, self.api, self.profile.readers)
        ended = await self.read(turn, path, self.api)
        turn.state = ended["state"]
        compare(self, turn, heard, lambda text: text == json.loads(ended["answer"])["text"])

    async def read(self, turn, path, headers):
        """The turn of a question as the API gives it."""
        answer = await self.insist("page", "GET", path, self.now(), headers, of=turn.kind)
        self.scan(answer.text, turn.earlier, path)
        found = [message["turn"] for message in json.loads(answer.text)["messages"]
                 if message["text"] == turn.question]
        if len(found) != 1 or not found[0]:
            self.broken(ONE_TURN, f"{turn.marker} has the turns {found} in its conversation")
            return None
        return found[0]

    async def listen(self, turn, headers, readers):
        """All readers of the events of a turn. One of twenty turns loses a reader once."""
        cut = random.randint(2, 6) if random.random() < 0.05 else None
        return await asyncio.gather(*(
            follow(self, turn, headers, cut if number == 0 else None)
            for number in range(readers)))
