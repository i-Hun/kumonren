#!/usr/bin/env python3
"""Two hubs serve turns together, and no turn fails while they are replaced.
One of them outlives an outage of the database.

From the repository root, with Python 3.12, psql and DATABASE_URL of a dedicated,
migrated, local database (postgres://user:password@127.0.0.1:5432/db):

    (cd apps/hub && gleam export erlang-shipment)
    (cd apps/engine && gleam export erlang-shipment)
    python3 test/scenarios/hub_replicas/run.py

The hubs and engines are the real ones, the model is scripted. In front of the
hubs stands what the Service of Kubernetes does: each connection goes to the next
ready hub, and a stopping one gets new connections for a moment longer.

upgrade: each hub in turn gets a successor and then SIGTERM. No turn may fail and
no model request may be sent twice. crash: SIGKILL, for the leader too. No turn
may fail, and a request whose answer the hub took along is sent again. outage: the
database is away. The hub that led ends, the other one leads and serves after it.

This says nothing about throughput: see test/scenarios/load/capacity.py.
"""

import argparse
import asyncio
import json
import os
import secrets
import signal
import socket
import subprocess
import sys
import time
from collections import Counter
from contextlib import ExitStack
from pathlib import Path
from urllib.parse import urlsplit

sys.path.insert(1, str(Path(__file__).resolve().parents[1] / "turn_signals"))

import local_stack as local
from company import Turn
from peers import Provider
from script import MARKER
from stack import SETTINGS, check
from wire import Client, Reply, json_reply, serve

PEOPLE = 6  # Conversations with an open turn all the time.
ENGINES = 2
ANSWER_SECONDS = 8  # Longer than a stopping hub waits in any case.
SETTLE_SECONDS = 5
# The pool of a hub then waits up to eight seconds before it connects again.
OUTAGE_SECONDS = 12
# Kubernetes tells the proxies of its nodes only after a moment.
ENDPOINT_SECONDS = 1
IDLE_SECONDS = 10
# An engine without work asks for a turn every five seconds and waits for signals.
IDLE_CONNECTIONS = 10
# A crash loses the answer of a request that is on its way. The hub sends it again
# when the provider must have given up, after the timeout of the model.
TURN_SECONDS = 240


class Model(local.Model):
    """Adds a task, then answers slowly. Knows how often each step was asked."""

    def __init__(self):
        super().__init__(secrets.token_hex(32))
        self.steps = Counter()

    async def handle(self, request):
        if request.method == "GET" and request.path.startswith("/signals/") and not self.object:
            # Another hub has just checked the bucket and taken its object away.
            return Reply(404, b"<Error><Code>NoSuchKey</Code></Error>", "application/xml")
        if (request.method, request.path) != ("POST", "/v1/chat/completions"):
            return await super().handle(request)
        asked = json.loads(request.body)
        messages = asked["messages"]
        questions = [(at, found[0]) for at, message in enumerate(messages)
                     if message["role"] == "user" and (found := MARKER.search(json.dumps(message)))]
        if not questions:
            return json_reply(400, {"error": "no question has a marker"})
        last, marker = questions[-1]
        step = sum(message["role"] == "tool" for message in messages[last:])
        self.steps[marker, step] += 1
        if step == 0:
            call = {"index": 0, "id": f"call-{marker}", "type": "function", "function": {
                "name": "tasks", "arguments": json.dumps({"action": "add", "title": marker})}}
            pieces, finish = [{"tool_calls": [call]}], "tool_calls"
        else:
            pieces, finish = [{"content": f"{marker} {part}. "} for part in range(10)], "stop"
        return Reply(200, self.slowly(asked["model"], pieces, finish), "text/event-stream")

    async def slowly(self, model, pieces, finish):
        async for piece in Provider.stream(self, model, pieces, 0, finish):
            await asyncio.sleep(ANSWER_SECONDS / 10)
            yield piece


class Hub:
    def __init__(self, name, settings, cleanup):
        with socket.socket() as reserved:
            reserved.bind((local.HOST, 0))
            self.port = reserved.getsockname()[1]
        self.name = name
        self.connections = 0
        self.child = cleanup.enter_context(
            local.shipment("hub", {**settings, "PORT": str(self.port)}))

    async def ready(self):
        await local.ready(Client(local.HOST, self.port, keep=False), self.child)


class Service:
    """Gives each connection to the next hub."""

    def __init__(self):
        self.hubs = []
        self.turn = 0

    async def connected(self, reader, writer):
        # A dead hub refuses until it leaves the list, as a dead pod does.
        try:
            hub = self.hubs[self.turn % len(self.hubs)]
            self.turn += 1
            back, there = await asyncio.open_connection(local.HOST, hub.port)
        except (OSError, ZeroDivisionError):
            writer.close()
            return
        hub.connections += 1
        await joined(reader, writer, back, there)


class Database:
    """Stands between the hubs and PostgreSQL, so that it can be away for them."""

    def __init__(self, pg):
        self.address = pg["PGHOST"], pg["PGPORT"]
        self.away = False
        self.writers = set()

    async def connected(self, reader, writer):
        if self.away:
            writer.close()
            return
        back, there = await asyncio.open_connection(*self.address)
        self.writers |= {writer, there}
        try:
            await joined(reader, writer, back, there)
        finally:
            self.writers -= {writer, there}

    async def outage(self):
        self.away = True
        for writer in list(self.writers):
            writer.close()
        await asyncio.sleep(OUTAGE_SECONDS)
        self.away = False


async def joined(reader, writer, back, there):
    try:
        await asyncio.gather(copy(reader, there), copy(back, writer))
    finally:
        there.close()
        writer.close()


async def copy(reader, writer):
    """One direction. Its end does not cut the other one off."""
    try:
        while piece := await reader.read(65536):
            writer.write(piece)
            await writer.drain()
        writer.write_eof()
    except OSError:
        writer.close()


class Run:
    def __init__(self, settings, auth, port, service, model, cleanup):
        self.settings, self.auth, self.service = settings, auth, service
        self.model, self.cleanup = model, cleanup
        self.client = Client(local.HOST, port, keep=False)
        self.asking = True
        self.done = []
        self.started = 0

    async def request(self, method, path, headers=None, body=b""):
        """A browser and a proxy in front of the hubs try again too. The request key makes
        that safe."""
        async with asyncio.timeout(60):
            while True:
                try:
                    answer = await self.client.request(
                        method, path, {**self.auth, **(headers or {})}, body)
                    if answer.status != 503:
                        return answer
                except (OSError, EOFError):
                    pass
                await asyncio.sleep(0.2)

    async def person(self, number):
        name = f"replicas-{secrets.token_hex(8)}"
        while self.asking:
            turn = Turn("personal", "replicas", "local", name, set())
            path = f"/api/v1/sessions/{name}"
            answer = await self.request(
                "POST", f"{path}/messages",
                {"idempotency-key": turn.key, "content-type": "application/json"},
                json.dumps({"text": turn.question}))
            check(answer.status == 202, f"send: HTTP {answer.status} {answer.text}")
            asked = time.monotonic()
            while True:
                answer = await self.request("GET", path)
                check(answer.status == 200, f"read: HTTP {answer.status}")
                shown = json.loads(answer.text)["messages"][-1]["turn"]
                if shown and shown["state"] not in ("running", "queued"):
                    break
                check(time.monotonic() - asked < TURN_SECONDS, f"{turn.marker} does not end")
                await asyncio.sleep(0.3)
            check(shown["state"] == "done", f"{turn.marker} is {shown}")
            check(turn.marker in shown["answer"], f"{turn.marker} has another answer")
            self.done.append((turn.marker, time.monotonic() - asked))

    async def hub(self):
        self.started += 1
        hub = Hub(f"hub {self.started}", self.settings, self.cleanup)
        await hub.ready()
        self.service.hubs.append(hub)
        return hub

    async def replace(self, old, sign):
        await self.hub()
        began = time.monotonic()
        os.kill(old.child.pid, sign)
        await asyncio.sleep(ENDPOINT_SECONDS)
        self.service.hubs.remove(old)
        await asyncio.to_thread(old.child.wait, 120)
        print(f"{old.name}: {signal.Signals(sign).name}, gone after "
              f"{time.monotonic() - began:.1f} s", flush=True)


def sql(pg, statement):
    done = subprocess.run(["psql", "-XAtqw", "-v", "ON_ERROR_STOP=1", "-c", statement],
                          env={"PATH": os.environ["PATH"], **pg}, capture_output=True, text=True)
    check(done.returncode == 0, done.stderr)
    return done.stdout.strip()


async def led(pg, before):
    async with asyncio.timeout(40):
        while (epoch := int(sql(pg, "select epoch from jobs.leadership"))) <= before:
            await asyncio.sleep(0.2)
    return epoch


async def idle(service):
    """Each hub has signals of its own, and an engine must not run from one to the other."""
    await asyncio.sleep(3)
    before = sum(hub.connections for hub in service.hubs)
    await asyncio.sleep(IDLE_SECONDS)
    count = sum(hub.connections for hub in service.hubs) - before
    print(f"idle: {count} connections of {ENGINES} engines in {IDLE_SECONDS} s", flush=True)
    check(count <= IDLE_CONNECTIONS * ENGINES / 2, "engines without work ask all the time")


async def phase(run, pg, name, sign, once):
    run.asking, run.done = True, []
    run.model.steps.clear()
    epoch = int(sql(pg, "select epoch from jobs.leadership"))
    pair = list(run.service.hubs)
    for hub in pair:
        hub.connections = 0
    people = asyncio.gather(*(run.person(number) for number in range(PEOPLE)))
    try:
        await asyncio.sleep(SETTLE_SECONDS)
        check(all(hub.connections for hub in pair), "a hub served nothing")
        for old in pair:
            await run.replace(old, sign)
            await asyncio.sleep(SETTLE_SECONDS)
        run.asking = False
        await people
    finally:
        people.cancel()
    # One of the two led, so there was an election. A new leader does the rest.
    await led(pg, epoch)
    repeated = {step: count for step, count in run.model.steps.items() if count > 1}
    check(not (once and repeated), f"asked the model again: {repeated}")
    slowest = max(seconds for _, seconds in run.done)
    print(f"{name}: {len(run.done)} turns done, none failed, {len(repeated)} model requests sent "
          f"again, the slowest turn {slowest:.0f} s", flush=True)


async def outage(run, pg, database):
    epoch = int(sql(pg, "select epoch from jobs.leadership"))
    pair = list(run.service.hubs)
    await database.outage()
    await led(pg, epoch)
    await asyncio.sleep(SETTLE_SECONDS)
    left = [hub for hub in pair if hub.child.poll() is None]
    check(len(left) == 1, f"{len(left)} of two hubs are left after an outage")
    run.service.hubs[:] = left
    run.asking, run.done = True, []
    people = asyncio.gather(*(run.person(number) for number in range(PEOPLE)))
    await asyncio.sleep(SETTLE_SECONDS)
    run.asking = False
    await people
    print(f"outage: {left[0].name} leads, {len(run.done)} turns done after it", flush=True)


async def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--only", choices=("upgrade", "crash", "outage"))
    only = parser.parse_args().only
    url = os.environ.get("DATABASE_URL", "")
    pg = local.database(url)
    model, service, database = Model(), Service(), Database(pg)
    token, engine_key = secrets.token_hex(32), secrets.token_hex(32)
    async with await serve(model.handle, local.HOST, 0) as provider, \
            await asyncio.start_server(service.connected, local.HOST, 0) as front, \
            await asyncio.start_server(database.connected, local.HOST, 0) as relay:
        login = urlsplit(url).netloc.rpartition("@")[0]
        there = f"{login}@{local.address(relay).removeprefix('http://')}"
        settings = {name: value for name, value in SETTINGS.items() if name.startswith("KUMONREN_")
                    and not name.startswith("KUMONREN_OIDC_") and name != "KUMONREN_PUBLIC_URL"}
        settings |= {
            "BIND": local.HOST, "KUMONREN_TOKEN": token,
            "DATABASE_URL": urlsplit(url)._replace(netloc=there).geturl(),
            "KUMONREN_ENGINE_TOKEN": engine_key, "KUMONREN_TURN_KEY": secrets.token_hex(32),
            "KUMONREN_MODEL_URL": local.address(provider) + "/v1", "KUMONREN_MODEL_KEY": model.key,
            "KUMONREN_S3_URL": local.address(provider), "KUMONREN_S3_BUCKET": "signals",
            "KUMONREN_S3_REGION": "local", "KUMONREN_S3_ACCESS_KEY": secrets.token_hex(16),
            "KUMONREN_S3_SECRET_KEY": secrets.token_hex(32), "KUMONREN_DRAIN_SECONDS": "90",
            "KUMONREN_MODEL_TIMEOUT_SECONDS": "20",
        }
        engine = {"KUMONREN_ENGINE_TOKEN": engine_key, "KUMONREN_HUB_URL": local.address(front),
                  "KUMONREN_ENGINE_CONCURRENCY": "4"}
        with ExitStack() as cleanup:
            run = Run(settings, {"authorization": f"Bearer {token}"},
                      front.sockets[0].getsockname()[1], service, model, cleanup)
            before = int(sql(pg, "select epoch from jobs.leadership"))
            # Both start at once, as the pods of a Deployment do.
            await asyncio.gather(run.hub(), run.hub())
            await led(pg, before)
            for _ in range(ENGINES):
                cleanup.enter_context(local.shipment("engine", engine))
            await idle(service)
            if only in (None, "upgrade"):
                await phase(run, pg, "upgrade", signal.SIGTERM, once=True)
            if only in (None, "crash"):
                await phase(run, pg, "crash", signal.SIGKILL, once=False)
            if only in (None, "outage"):
                await outage(run, pg, database)


if __name__ == "__main__":
    asyncio.run(main())
