"""The records that people keep in the memory of the hub and share with their teams."""

import asyncio
import json
import random
import re
import secrets
from dataclasses import dataclass

from record import PRIVATE

MEMORY = "each memory record is there once, with its person and the teams it was shared with"
MEMO = re.compile(r"memo-[0-9a-f]{16}")
WRITE_EVERY = 2


@dataclass(eq=False)
class Memo:
    marker: str
    author: str
    number: int  # Of the author.
    team: str
    id: str | None = None  # None until the hub has said that it is stored.
    shares: bool = False  # Somebody has asked for it.
    copy: str | None = None  # The id of the copy in the team.

    @property
    def text(self):
        return f"Remember {self.marker}."


class Memories:
    def __init__(self, crowd):
        self.crowd = crowd
        self.memos = {}  # By marker.

    async def write(self):
        due = self.crowd.now()
        while True:
            due += WRITE_EVERY
            await self.crowd.wait(due)
            self.crowd.spawn(self.remember(random.choice(self.crowd.online), due))

    async def remember(self, person, due):
        memo = Memo(f"memo-{secrets.token_hex(8)}", person.id, person.number, person.team)
        self.memos[memo.marker] = memo
        memo.id = await self.twice(
            person, "/api/v1/memories", {"text": memo.text}, due, secrets.token_hex(16))
        await asyncio.sleep(random.uniform(1, 5))
        await self.read(person, "/api/v1/memories", lambda memo: memo.author == person.id
                        and (True, memo.id))
        if random.random() < 1 / 3:
            await self.share(person, memo)

    async def share(self, person, memo):
        crowd, team = self.crowd, memo.team
        crowd.checks["shared a memory record"] += 1
        memo.shares = True
        memo.copy = await self.twice(
            person, f"/api/v1/memories/{memo.id}/share", {"team": team}, crowd.now())
        path = f"/api/v1/teams/{team}/memories"
        colleagues = [other for other in crowd.online if other.team == team and other != person]
        if colleagues:
            crowd.checks["a colleague looked for it"] += 1
            await self.read(random.choice(colleagues), path,
                            lambda memo: memo.team == team and (memo.shares, memo.copy))
        strangers = [other for other in crowd.online if other.team != team]
        if strangers:
            crowd.checks["asked for the records of a foreign team"] += 1
            await crowd.refusal(path, {"cookie": random.choice(strangers).cookie})

    async def twice(self, person, path, body, due, key=None):
        """The id that the hub gave. One of five sends the same again and must get it too."""
        crowd = self.crowd
        headers = {**person.write_headers, "content-type": "application/json"}
        if key:
            headers["idempotency-key"] = key
        send = lambda due: crowd.insist(
            "memory write", "POST", path, due, headers, json.dumps(body))
        stored = json.loads((await send(due)).text)
        if random.random() < 0.2:
            crowd.checks["memory record sent twice"] += 1
            again = json.loads((await send(crowd.now())).text)
            if again != {"id": stored["id"], "replayed": True}:
                crowd.broken(MEMORY, f"{body} sent again gives {again}, not {stored['id']}")
        return stored["id"]

    async def read(self, person, path, belongs):
        """`belongs` gives for a memo of this list whether it may be there, and the id if it
        must be: that of a memo which was stored before the list was asked for."""
        crowd = self.crowd
        must = {memo.marker: found[1] for memo in self.memos.values()
                if (found := belongs(memo)) and found[1]}
        answer = await crowd.call(
            "memory read", "GET", path, crowd.now(), {"cookie": person.cookie})
        if not answer:
            return
        crowd.checks["read lists of memory records"] += 1
        who = f"{path} of person {person.number}"
        there = {}
        for record in json.loads(answer.text)["memories"]:
            found = MEMO.search(record["text"])
            memo = self.memos.get(found[0]) if found else None
            if not memo or not (allowed := belongs(memo)) or not allowed[0]:
                crowd.broken(PRIVATE, f"{who} shows {record['text'][:80]!r}")
            elif memo.marker in there:
                crowd.broken(MEMORY, f"{who} has {memo.marker} twice")
            elif record["text"] != memo.text or record["origin"] != (
                    {"kind": "person", "author": memo.author} if path == "/api/v1/memories" else
                    {"kind": "shared", "author": memo.author, "source_id": memo.id}):
                crowd.broken(MEMORY, f"{who} has {memo.marker} changed: {record}")
            else:
                there[memo.marker] = record["id"]
        for marker, number in must.items():
            if there.get(marker) != number:
                crowd.broken(MEMORY, f"{who} has {marker} as {there.get(marker)}, not {number}")
