"""The size of the load, a person and a question."""

import asyncio
import hashlib
import secrets
from collections import defaultdict
from dataclasses import dataclass, field

from script import COMPLETION_TOKENS, PROMPT_TOKENS

ISSUER = "https://people.test:8443"
# The local user had it before the company sign-in. Only its history is left.
TEAM = "readers"
MODEL = "synthetic-model"
# Microdollars for a million tokens: one for a token of the input, ten for one of the output.
INPUT_PRICE, OUTPUT_PRICE = 1_000_000, 10_000_000
# As packages/models computes it: rounded up once at the end.
COST = -(-(PROMPT_TOKENS * INPUT_PRICE + COMPLETION_TOKENS * OUTPUT_PRICE)
         // 1_000_000)
BUDGET = 1_000_000_000_000
TURNS_OF_SESSION = 5
REQUESTS_OF_TURN = 2


@dataclass(frozen=True)
class Profile:
    name: str
    registered: int
    teams: int
    history: int  # Paid requests.
    online: int
    sign_ins: float  # A second, as `turns`.
    page_every: float
    turns: float
    steady: float
    engines: int
    burst: float  # Times the turns, for `burst_seconds`.
    burst_seconds: float
    gates_latency: bool
    team_size: int = 20
    readers: int = 8  # Of each team turn, so that about 300 streams are open.
    concurrency: int = 8  # Pinned for this load, not the installation default.
    hubs: int = 1
    hub_cpus: float = 4  # Of each hub.
    stops: int = 0  # Personal turns that are stopped in any case.


PROFILES = {
    "company": Profile(
        "company", registered=5000, teams=250, history=100_000, online=1500, sign_ins=25,
        page_every=60, turns=7.5, steady=600, engines=24, burst=3,
        burst_seconds=60, gates_latency=True),
    # About a thousand people: a fifth of the company.
    "thousand": Profile(
        "thousand", registered=1000, teams=50, history=50_000, online=300, sign_ins=10,
        page_every=60, turns=1.5, steady=600, engines=6, burst=3,
        burst_seconds=60, gates_latency=True, hubs=2, hub_cpus=2),
    # For CI with four processors: a shared computer gives no steady times.
    "short": Profile(
        "short", registered=300, teams=15, history=2000, online=60, sign_ins=10,
        page_every=10, turns=0.8, steady=45, engines=3, burst=4,
        burst_seconds=15, gates_latency=False, stops=2),
}


def person_id(number):
    """The id that `seed` gives to a person, so that the runner knows it without asking."""
    return hashlib.md5(f"person-{number}".encode()).hexdigest()


def team_of(profile, number):
    """The team that `seed` puts a person into."""
    return f"t-{(number - 1) // profile.team_size + 1}"


def sessions_of(profile):
    return profile.history // REQUESTS_OF_TURN // TURNS_OF_SESSION


def old_names(profile):
    """The names of the conversations in the history of each person, as `seed` spreads them:
    every fifth is of the local user, the others go around."""
    names = defaultdict(list)
    for number in range(1, sessions_of(profile) + 1):
        if number % 5:
            names[(number - number // 5 - 1) % profile.registered + 1].append(f"old-{number}")
    return names


@dataclass(eq=False)
class Person:
    number: int
    old: list  # Names of conversations from before the run.
    cookie: str = ""
    form_key: str = ""
    talks: dict = field(default_factory=dict)  # Name to the ordered turns of this conversation.
    markers: set = field(default_factory=set)  # Those of all conversations.
    busy: bool = False
    team: str = ""

    @property
    def id(self):
        return person_id(self.number)

    @property
    def write_headers(self):
        return {"cookie": self.cookie, "x-form-key": self.form_key}


@dataclass(eq=False)
class Turn:
    """What the runner knows of one question. `earlier` are the markers of the same
    conversation, its own too."""

    kind: str
    phase: str
    person: str
    name: str
    earlier: set
    marker: str = field(default_factory=lambda: f"load-{secrets.token_hex(8)}")
    key: str = field(default_factory=lambda: secrets.token_hex(32).upper())
    accepted: bool = False
    tries: int = 0
    state: str = "open"
    turn_id: str | None = None
    stop_answered_at: float | None = None
    sequence: int = 1
    answer: str | None = None
    events: int = 0
    team: str = ""  # Whose agent was asked, for the kind "team".

    @property
    def question(self):
        return f"Work on {self.marker}."


async def until(due):
    """Waits for a moment of the loop and returns how late it woke."""
    loop = asyncio.get_running_loop()
    if (left := due - loop.time()) > 0:
        await asyncio.sleep(left)
    return loop.time() - due
