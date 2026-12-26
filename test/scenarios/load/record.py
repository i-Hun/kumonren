"""What the runner counts, and one request to the hub with its failures."""

import asyncio
import random
import time
import traceback
from collections import Counter, defaultdict

import wire
from company import until
from script import MARKER

# Here a refusal with 503 is allowed: the load is above what is promised.
ABOVE = ("burst", "recovery")
PRIVATE = "nobody sees anything of another person"
ERROR_SAMPLES = 60
SAME_SAMPLES = 3
LONGEST_PAUSE = 10


async def pause(tries):
    """Between two tries, the longer the more of them failed. A hub that is down must not
    make the runner the busiest program of the computer."""
    await asyncio.sleep(min(LONGEST_PAUSE, random.uniform(1, 2) * 1.5 ** min(tries - 1, 9)))


class Record:
    def __init__(self, hub):
        self.hub = hub
        self.phase = None
        self.samples = defaultdict(list)  # By phase and kind.
        self.requests, self.refused, self.errors = Counter(), Counter(), Counter()
        self.error_texts = Counter()
        self.error_samples = []
        self.phases = {}  # When each one began, by the clock.
        self.wrong = defaultdict(list)  # Broken rules by their name.
        self.checks = Counter()
        self.streams = Counter()  # Readers of events by who they are.
        self.tasks = set()

    async def end(self):
        tasks = list(self.tasks)
        for task in tasks:
            task.cancel()
        await asyncio.gather(*tasks, return_exceptions=True)

    def spawn(self, work):
        async def guarded():
            try:
                await work
            except Exception:
                self.broken("the runner has no defect", traceback.format_exc(limit=-3))

        task = asyncio.create_task(guarded())
        self.tasks.add(task)
        task.add_done_callback(self.tasks.discard)

    def broken(self, rule, text):
        self.wrong[rule].append(text)

    def fail(self, phase, text, of=None, detail=""):
        """`of` is the kind of the turn, and `detail` what differs in errors of the same text."""
        self.errors[phase] += 1
        self.error_texts[text] += 1
        if self.error_texts[text] <= SAME_SAMPLES and len(self.error_samples) < ERROR_SAMPLES:
            self.error_samples.append({
                "phase": phase, "seconds": round(time.time() - self.phases[phase], 1),
                "turn": of, "text": text, "detail": detail})

    async def wait(self, due):
        self.samples[self.phase, "runner lag"].append(await until(due))

    def now(self):
        return asyncio.get_running_loop().time()

    async def call(self, kind, method, path, due, headers, body=b"", wanted=(200,), of=None):
        """The answer if it has a wanted status, else None: the failure is counted."""
        phase = self.phase
        self.requests[phase] += 1
        try:
            answer = await self.hub.request(method, path, headers, body)
        except wire.FAILURES as error:
            self.fail(phase, f"{kind}: {type(error).__name__} {error}", of)
            return None
        finally:
            self.samples[phase, kind].append(self.now() - due)
        if answer.status in wanted:
            return answer
        if answer.status == 503 and phase in ABOVE:
            self.refused[phase] += 1
        else:
            self.fail(phase, f"{kind}: {answer.status} {answer.text[:200]!r}", of)
        return None

    async def insist(self, kind, method, path, due, headers, body=b"", wanted=(200,), of=None):
        """A person or a program that asks again until it has an answer."""
        tries = 0
        while not (answer := await self.call(
                kind, method, path, due, headers, body, wanted, of)):
            tries += 1
            await pause(tries)
            due = self.now()
        return answer

    def scan(self, text, allowed, where):
        self.checks["scanned pages and streams"] += 1
        if foreign := set(MARKER.findall(text)) - allowed:
            self.broken(PRIVATE,
                        f"{where} shows {', '.join(sorted(foreign))}")
