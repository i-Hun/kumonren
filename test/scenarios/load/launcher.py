"""The synthetic launcher: it asks the hub as the real one does and starts no container."""

import asyncio
import hashlib
import hmac
import json
import secrets
import time
from collections import Counter, defaultdict

import wire
from script import COMMAND, MARKER, START
from wire import Reply, json_reply, same_secret

# How long the hub may take to answer, as in apps/launcher/src/launcher/operation.gleam.
CALLBACK_SECONDS = {"state": 2, "stop": 4, "command": 10, "start": 10}
WITHDRAW_CALLBACK_SECONDS = 10
WITHDRAW_SECONDS = 300
LONGEST_PAUSE = 30
REFUSED = (401, 403, 409, 422)


def sandbox_key(secret, name):
    """As packages/identity derives it."""
    return hmac.new(secret.encode(), f"kumonren.sandbox.v1/{name}".encode(),
                    hashlib.sha256).hexdigest()


class Launcher:
    """Asks the hub before and after each operation of a turn, as apps/launcher does."""

    def __init__(self, token, hub, pause=1):
        self.token = token
        self.hub = hub
        self.pause = pause  # Before the second try of a withdrawal.
        self.awake = {}  # The name of a sandbox and the event of its stop.
        self.awake_peak = 0
        self.commands = defaultdict(list)
        self.running = Counter()
        self.overlaps = []
        self.failures = Counter()
        self.lost = []  # Admissions without a clear answer and what became of them.
        self.slowest = 0
        self.background = set()

    def stats(self):
        return {"awake": len(self.awake), "awake_peak": self.awake_peak,
                "commands": self.commands, "overlaps": self.overlaps,
                "callback_failures": self.failures, "slowest_callback": self.slowest,
                "lost": self.lost}

    async def handle(self, request):
        if request.path == "/readyz":
            return Reply()
        match request.path.strip("/").split("/"):
            case ["v1", "sandboxes", name, *rest]:
                pass
            case _:
                return Reply(404)
        given = request.headers.get("authorization")
        turn = None
        if not same_secret(given, f"Bearer {self.token}"):
            turn = {"turn_id": request.headers.get("x-kumonren-turn-id"),
                    "token": request.headers.get("x-kumonren-turn-token")}
            opens = same_secret(given, f"Bearer {sandbox_key(self.token, name)}")
            if request.method == "DELETE" or not opens or not all(turn.values()):
                return json_reply(401, {"error": "unauthorized"})
        match request.method, rest:
            case "GET", []:
                return await self.operate(turn, name, "state", self.state(name))
            case "PUT", []:
                return await self.operate(turn, name, "start", self.start(name))
            case "DELETE", []:
                return self.gone(name)
            case "POST", ["stop"]:
                return await self.operate(turn, name, "stop", self.stop(name))
            case "POST", ["commands"]:
                command = json.loads(request.body)["command"]
                return await self.operate(turn, name, "command", self.command(name, command))
        return Reply(404)

    async def operate(self, turn, name, action, work):
        """`work` gives the reply and whether the driver is known to be done with it."""
        if turn is None:
            return (await work)[0]
        operation = {"operation_id": secrets.token_hex(16)}
        fields = {**operation, "sandbox": name, "action": action, **turn}
        seconds = CALLBACK_SECONDS[action]
        status = await self.callback("admit", fields, seconds)
        if status != 204:
            work.close()
            if status in REFUSED:
                self.failures["admit_refused"] += 1
                return json_reply(401, {"error": "unauthorized"})
            lost = {"at": time.time(), "turn_id": turn["turn_id"], "action": action,
                    "withdrawal": "pending"}
            self.lost.append(lost)
            self.spawn(self.withdraw(fields, lost))
            return json_reply(503, {"error": "outcome_unknown"})
        reply, done = await work
        if not done:
            # The real one watches the sandbox until it is silent, and the engine need not
            # wait for that. Ours is silent at once.
            self.spawn(self.finish(operation, seconds))
            return reply
        if not await self.finish(operation, seconds):
            return json_reply(503, {"error": "outcome_unknown"})
        return reply

    def spawn(self, work):
        task = asyncio.create_task(work)
        self.background.add(task)
        task.add_done_callback(self.background.discard)

    async def withdraw(self, fields, lost):
        """The hub may have admitted what we did not run: it hears so until it says yes. A
        refusal ends it, also that of a hub without this route."""
        end = time.monotonic() + WITHDRAW_SECONDS
        pause = self.pause
        while True:
            status = await self.callback("withdraw", fields, WITHDRAW_CALLBACK_SECONDS)
            if status == 204 or status == 404 or status in REFUSED:
                lost["withdrawal"] = "confirmed" if status == 204 else f"refused with {status}"
                return
            if time.monotonic() + pause >= end:
                lost["withdrawal"] = "given up"
                return
            await asyncio.sleep(pause)
            pause = min(2 * pause, LONGEST_PAUSE)

    async def finish(self, operation, seconds):
        finished = await self.callback("finish", operation, seconds) == 204
        if not finished:
            self.failures["finish_lost"] += 1
        return finished

    async def callback(self, path, fields, seconds):
        """The status, or None when the hub gave no answer in time."""
        began = time.monotonic()
        try:
            return (await self.hub.request(
                "POST", f"/internal/v1/sandbox-operations/{path}",
                {"authorization": f"Bearer {self.token}", "content-type": "application/json"},
                json.dumps(fields), seconds)).status
        except wire.FAILURES:
            return None
        finally:
            self.slowest = max(self.slowest, time.monotonic() - began)

    async def state(self, name):
        return json_reply(200, {"state": "running" if name in self.awake else "absent"}), True

    async def start(self, name):
        if name not in self.awake:
            await asyncio.sleep(START)
            self.awake.setdefault(name, asyncio.Event())
            self.awake_peak = max(self.awake_peak, len(self.awake))
        return Reply(204), True

    async def stop(self, name):
        return self.gone(name), False

    def gone(self, name):
        if stopped := self.awake.pop(name, None):
            stopped.set()
        return Reply(204)

    async def command(self, name, command):
        if name not in self.awake:
            return json_reply(409, {"error": "not_running"}), True
        markers = MARKER.findall(command)
        for marker in markers:
            self.commands[marker].append(name)
        if self.running[name]:
            self.overlaps.append([name, *markers])
        self.running[name] += 1
        try:
            async with asyncio.timeout(COMMAND):
                await self.awake[name].wait()
            return json_reply(503, {"error": "outcome_unknown"}), False
        except TimeoutError:
            return json_reply(200, {"exit_code": 0, "timed_out": False, "cut": False,
                                    "output": f"{name} {' '.join(markers)}\n"}), True
        finally:
            self.running[name] -= 1
