"""The synthetic side alone, on loopback: against openssl and by cases made by hand."""

import asyncio
import json
import os
import shutil
import ssl
import time
from datetime import UTC, datetime

import machine
import peers
import stack as stacks
import wire
from company import PROFILES, Turn, old_names
from judge_check import check_judge
from launcher import sandbox_key
from people import Crowd
from record import Record
from script import ABOUT, PROMPT_TOKENS, STEPS
from stack import certificates, openssl, same
from streams import ENDINGS, follow
from web_check import check_web


async def served(handle, tls=None):
    """The port of a server on loopback."""
    server = await wire.serve(handle, "127.0.0.1", 0, tls)
    return server.sockets[0].getsockname()[1]


async def self_check(files):
    await check_web()
    await check_provider()
    await check_people(files)
    await check_launcher()
    await check_withdrawals()
    await check_wire()
    await check_streams()
    await check_resumed_times()
    await check_retries()
    check_stack(files)
    check_judge()
    check_machine(files)
    print("ok: provider, MCP server, people, launcher, wire client, streams, stack, judge "
          "and computer")


MARKER, OTHER = "load-" + "a" * 16, "load-" + "b" * 16


async def check_provider():
    """The steps of a turn with the MCP server, the stream and the names of a leak."""
    provider, tools = peers.Provider("key", pace=0.01), peers.Tools()
    same(json.loads(tools.published()).get("key"), "shared", "the company server key owner")
    client = wire.Client("127.0.0.1", await served(peers.measured(provider, wire.Lag())))
    server = wire.Client("127.0.0.1", await served(tools.handle))
    offered = [{"type": "function", "function": {"name": name}} for name in ("bash", "tasks")]
    head = {"authorization": "Bearer key", "content-type": "application/json"}

    async def complete(messages, stream):
        return await client.request("POST", "/v1/chat/completions", head, json.dumps(
            {"model": "m", "messages": messages, "tools": offered, "stream": stream}))

    messages = [{"role": "user", "content": f"Work on {OTHER}."},
                {"role": "user", "content": f"Work on {MARKER}."}]
    for step in STEPS["personal"][:-1]:
        reply = json.loads((await complete(messages, False)).text)
        call = reply["choices"][0]["message"]["tool_calls"][0]
        same(call["function"]["name"], step, "a step")
        asked, result = json.loads(call["function"]["arguments"]), "done"
        if step == "tasks":
            same(asked, {"action": "add", "title": MARKER}, "the personal task")
        elif step == "find_tools":
            result = f"other/thing: Else\ntools/lookup (a person has to allow each call): {ABOUT}"
        elif step == "describe_tool":
            same(asked, {"tool": "tools/lookup"}, "the found tool")
        elif step == "call_tool":
            same(asked["tool"], "tools/lookup", "the called tool")
            sent = {"jsonrpc": "2.0", "id": 1, "method": "tools/call",
                    "params": {"name": "lookup", "arguments": asked["arguments"]}}
            answer = json.loads((await server.request("POST", "/mcp", {}, json.dumps(sent))).text)
            [part] = answer["result"]["content"]
            result = part["text"]
        messages.append({"role": "tool", "tool_call_id": call["id"], "content": result})
    lost = [*messages[2:-1], {**messages[-1], "content": "outcome unknown"}]
    provider.reply(MARKER, len(lost), None, messages, lost)
    same(provider.looked_up, set(), "a lookup without its result")
    streamed = await complete(messages, True)
    chunks = [line[6:] for line in streamed.text.splitlines() if line.startswith("data: ")]
    same(chunks[-1], "[DONE]", "the end of the stream")
    chunks = [json.loads(chunk) for chunk in chunks[:-1]]
    text = "".join(choice["delta"].get("content", "")
                   for chunk in chunks for choice in chunk["choices"])
    same(text, peers.answer_text(MARKER, [OTHER, MARKER]), "the streamed answer")
    same(chunks[-1]["usage"]["prompt_tokens"], PROMPT_TOKENS, "the usage")
    same((await client.request("POST", "/v1/chat/completions", {}, "{}")).status, 401, "no key")
    stats = json.loads((await client.request("GET", "/stats")).text)
    same((stats["calls"], stats["repeated"], stats["looked_up"], stats["lag"]),
         (6, [], [MARKER], []), "the count of requests")
    same(tools.calls, {MARKER: 1}, "the count of the MCP server")
    same(client.opened, 1, "connections of requests one after another")


async def check_people(files):
    """openssl accepts what we sign, over TLS and with the right name only."""
    certificates(files)
    same((files / "ca.crt").stat().st_mode & 4, 4, "hub can read the test CA")
    provider = peers.People(files / "signing.json", "https://people.test:8443")
    tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    tls.load_cert_chain(files / "server.crt", files / "server.key")
    trust = ssl.create_default_context(cafile=files / "ca.crt")
    port = await served(provider.handle, tls)
    browser = wire.Client("127.0.0.1", port, trust, "people.test")
    code = peers.pack({"sub": "person-7", "nonce": "n", "name": "Person 7"})
    form = {"content-type": "application/x-www-form-urlencoded"}
    token = json.loads((await browser.request("POST", "/token", form, f"code={code}")).text)
    signed, _, signature = token["id_token"].rpartition(".")
    (files / "signature").write_bytes(peers.unbase64(signature))
    openssl("rsa", "-in", str(files / "signing.key"), "-pubout",
                   "-out", str(files / "signing.pub"))
    openssl("dgst", "-sha256", "-verify", str(files / "signing.pub"),
                   "-signature", str(files / "signature"), given=signed.encode())
    claims = json.loads(peers.unbase64(signed.split(".")[1]))
    same((claims["sub"], claims["nonce"]), ("person-7", "n"), "the claims")
    again = json.loads((await browser.request(
        "POST", "/token", form, f"refresh_token={token['refresh_token']}")).text)
    claims = json.loads(peers.unbase64(again["id_token"].split(".")[1]))
    same((claims["sub"], "nonce" in claims), ("person-7", False), "a refreshed token")


async def check_launcher():
    """Every operation asks the hub, and a stop interrupts a command."""
    asked = []

    async def hub(request):
        asked.append((request.path.rsplit("/", 1)[1], json.loads(request.body).get("action")))
        return wire.Reply(204)

    launcher = peers.Launcher("secret", wire.Client("127.0.0.1", await served(hub)))
    engine = wire.Client("127.0.0.1", await served(launcher.handle))
    keys = {"authorization": "Bearer " + sandbox_key("secret", "one"),
            "x-kumonren-turn-id": "t", "x-kumonren-turn-token": "p"}
    command = json.dumps({"command": f"echo {MARKER}", "timeout_seconds": 5})
    run = lambda: engine.request("POST", "/v1/sandboxes/one/commands", keys, command)
    same((await run()).status, 409, "a command in a sandbox that is absent")
    same((await engine.request("PUT", "/v1/sandboxes/one", keys)).status, 204, "the start")
    same(json.loads((await run()).text)["output"], f"one {MARKER}\n", "the output")
    running = asyncio.create_task(run())
    await asyncio.sleep(0.1)
    same((await engine.request("POST", "/v1/sandboxes/one/stop", keys)).status, 204, "the stop")
    same((await running).status, 503, "a command that was interrupted")
    same((await engine.request("DELETE", "/v1/sandboxes/one", keys)).status, 401, "no right")
    same((await engine.request("GET", "/v1/sandboxes/two", keys)).status, 401, "another sandbox")
    await asyncio.sleep(0.05)
    same(sorted(asked), sorted([("admit", "command")] * 3 + [("admit", "start"), ("admit", "stop")]
                               + [("finish", None)] * 5), "the callbacks")


async def check_withdrawals():
    """What the hub did not clearly admit is not run and is taken back until it says yes."""
    asked = []
    answers = {"admit": [503, 503, 401], "withdraw": [503, 500, 204, 404]}

    async def hub(request):
        step, fields = request.path.rsplit("/", 1)[1], json.loads(request.body)
        asked.append((step, fields))
        return wire.Reply(answers[step].pop(0))

    client = wire.Client("127.0.0.1", await served(hub))
    launcher = peers.Launcher("secret", client, pause=0.01)
    engine = wire.Client("127.0.0.1", await served(launcher.handle))
    keys = {"authorization": "Bearer " + sandbox_key("secret", "one"),
            "x-kumonren-turn-id": "t", "x-kumonren-turn-token": "p"}
    for status in (503, 503, 401):
        same((await engine.request("PUT", "/v1/sandboxes/one", keys)).status, status, "a start")
        await asyncio.sleep(0.2)
    same(launcher.awake, {}, "sandboxes that started without a right")
    same([step for step, _ in asked],
         ["admit", *["withdraw"] * 3, "admit", "withdraw", "admit"], "the callbacks")
    sent_fields = [fields for step, fields in asked[:4]]
    same(sent_fields, sent_fields[:1] * 4, "the fields of a withdrawal")
    same([(lost["turn_id"], lost["action"], lost["withdrawal"]) for lost in launcher.lost],
         [("t", "start", "confirmed"), ("t", "start", "refused with 404")], "the lost ones")


async def check_wire():
    """Events that arrive cut anywhere, chunked or until the end of the connection."""
    raw = b'id: 1\nevent: message\ndata: {"a":1}\n\nretry: 5\nid: 2\ndata: x\ndata: y\n\n'

    async def cut(request):
        async def pieces():
            for at in range(0, len(raw), 7):
                yield raw[at:at + 7]
        return wire.Reply(200, pieces(), "text/event-stream")

    async def bare(reader, writer):
        await reader.readuntil(b"\r\n\r\n")
        writer.write(b"HTTP/1.1 200 OK\r\ncontent-type: text/event-stream\r\n\r\n" + raw)
        await writer.drain()
        writer.close()

    for listener in (await wire.serve(cut, "127.0.0.1", 0),
                     await asyncio.start_server(bare, "127.0.0.1", 0)):
        reader = wire.Client("127.0.0.1", listener.sockets[0].getsockname()[1])
        async with reader.stream("/", {}) as (status, events):
            same((status, [event async for event in events]),
                 (200, [("1", '{"a":1}'), ("2", "x\ny")]), "the events")
            same(events.retry, 0.005, "the pause that the stream asks for")


async def check_resumed_times():
    """What a reader waited for while the hub had ended its stream."""
    def event(number, kind, at):
        data = {"sequence": number, "kind": kind,
                "created_at": datetime.fromtimestamp(at, UTC).isoformat()}
        return f"id: {number}\nretry: 50\ndata: {json.dumps(data)}\n\n".encode()

    missed = []

    async def hub(request):
        async def pieces():
            if "last-event-id" not in request.headers:
                yield event(1, "turn.opened", time.time() - 100)
                missed.append(time.time())
            else:
                yield event(2, "turn.done", missed[0])
        return wire.Reply(200, pieces(), "text/event-stream")

    record = Record(wire.Client("127.0.0.1", await served(hub)))
    record.phase, record.phases = "steady", {"steady": 0}
    turn = Turn("personal", "steady", "p", "n", set(), MARKER, turn_id="1")
    await follow(record, turn, {"cookie": "c"})
    [waited] = record.samples["steady", "event after a resumed stream"]
    same(waited >= 0.05, True, f"the wait across the pause, {waited:.3f} s")


async def check_retries():
    """A message is timed from its first try too, and two turns of a short run are stopped."""
    statuses = [500, 202]
    sent = []

    async def hub(request):
        sent.append((request.headers["idempotency-key"], request.body))
        return wire.json_reply(statuses.pop(0), {"sequence": 1, "replayed": True})

    crowd = Crowd(wire.Client("127.0.0.1", await served(hub)), PROFILES["short"], "t",
                  old_names(PROFILES["short"]))
    crowd.enter("steady", 0)
    turn = Turn("personal", "steady", "person", "n", set(), MARKER)
    await crowd.send(turn, crowd.now(), {"cookie": "session", "x-form-key": "form"})
    same(sent, [(turn.key, json.dumps({"text": turn.question}).encode())] * 2,
         "the same key and question after a lost receipt")
    same(dict(crowd.wrong), {}, "replay after a lost receipt")
    whole = crowd.samples["steady", "message, with its retries"]
    tries = crowd.samples["steady", "message"]
    same((len(whole), len(tries), whole[0] > 1, max(tries) < 1), (1, 2, True, True),
         "one message of two tries")
    same([crowd.takes_stop() for _ in range(4)], [True, True, False, False], "who is stopped")
    crowd.enter("burst", 0)
    crowd.stopping = 0
    same(crowd.takes_stop(), False, "a stop outside of the steady phase")


def check_stack(files):
    """It does not take over the containers of a run, and builds the source it is told."""
    class Docker(stacks.Stack):
        running = ["x"]

        def run(self, command, text=None):
            self.commands.append((command, self.settings.get("LOAD_SCENARIO")))
            return "\n".join(self.running) if command[:2] == ["docker", "ps"] else ""

    source = files / "source"
    (source / "deploy/compose").mkdir(parents=True)
    (source / "deploy/compose/compose.yaml").touch()
    for replace, removed in ((False, False), (True, True)):
        docker = Docker(PROFILES["short"], source=source, replace=replace)
        docker.commands = []
        try:
            with docker:
                pass
            refused = False
        except SystemExit:
            refused = True
        same((refused, any("down" in command for command, _ in docker.commands)),
             (not removed, removed), f"a run beside another, replace {replace}")
    built = [(command, scenario) for command, scenario in docker.commands if "build" in command]
    same((str(source / "deploy/compose/compose.yaml") in built[0][0], built[0][1]),
         (True, str(stacks.HERE)), "the compose file of the source, the scenario of here")
    same(stacks.measured_code(source), "not a git checkout", "the code of a plain directory")
    same(docker.settings["KUMONREN_ENGINE_CONCURRENCY"], "8", "workers of a load engine")


async def check_streams():
    """A browser goes on after the hub has ended its stream, a program with the token too, but
    for that one it is an error."""
    event = lambda number, kind: "id: {0}\nretry: 5\ndata: {1}\n\n".format(number, json.dumps({
        "sequence": number, "kind": kind, "created_at": "2026-01-01T00:00:00Z"})).encode()

    async def hub(request):
        async def pieces():
            if "last-event-id" not in request.headers:
                yield event(1, "turn.opened")
            else:
                same(request.headers["last-event-id"], "1", "where a reader goes on")
                yield event(2, "turn.done")
        return wire.Reply(200, pieces(), "text/event-stream")

    port = await served(hub)
    for headers, errors, broken in (({"cookie": "c"}, 0, 0), ({"authorization": "a"}, 1, 1)):
        record = Record(wire.Client("127.0.0.1", port))
        record.phase, record.phases = "steady", {"steady": 0}
        turn = Turn("personal", "steady", "p", "n", set(), MARKER, turn_id="1")
        events = await follow(record, turn, headers)
        same([number for number, _ in events], ["1", "2"], "the events of a stream in two parts")
        same((record.errors.total(), len(record.wrong[ENDINGS])), (errors, broken), "its errors")
        same(record.samples["steady", "event"], [], "times of events from before")
        counted = ({"personal: people": 1, "personal: people, ended by the hub": 1}
                   if "cookie" in headers else {"token": 1})
        same(dict(record.streams), counted, "readers by the kind of their turn")


def check_machine(files):
    """What a computer says of itself, from files made by hand, and when it is busy."""
    printed = ("Compare file sync methods using one 8kB write:\n"
               "        open_datasync      900.000 ops/sec    1111 usecs/op\n"
               "        fdatasync          150.000 ops/sec    6667 usecs/op\n"
               "Compare file sync methods using two 8kB writes:\n"
               "        fdatasync           50.000 ops/sec   20000 usecs/op\n")
    same(machine.flush_ms(printed), 6.667, "the flush of one write")
    same(machine.flush_ms("fdatasync n/a"), None, "no flush in the output")

    def write(path, text):
        (files / "computer" / path).parent.mkdir(parents=True, exist_ok=True)
        (files / "computer" / path).write_text(text)

    ticks = os.sysconf("SC_CLK_TCK")
    scope = "sys/fs/cgroup/own.slice/docker-abc.scope/cpu.stat"

    def busy(seconds, container):
        # Idle, waiting for the disk and the guest, who is in user already, do not count.
        write("proc/stat", f"cpu {seconds * ticks} 0 0 999999 999999 0 0 0 777 0\n")
        write(scope, f"usage_usec {container * 1_000_000}\nuser_usec 1\n")

    now, own = [100.0], [1.0]
    computer = machine.Machine(files / "computer", lambda: own[0], lambda: now[0])
    write("proc/pressure/cpu", "some avg10=12.50 avg60=1.00 avg300=1.00 total=5\n")
    busy(1000, 50)
    first = computer.read(["abc"])
    same((first["waiting for a processor, %"], "waiting for the disk, %" in first,
          machine.OTHER in first), (12.5, False, False), "the first reading")
    busy(1040, 60)
    now[0], own[0] = 110.0, 6.0
    same(computer.read(["abc"])[machine.OTHER], 2.5, "other work: 40 s less 10 and 5 in 10 s")
    same(computer.read(["abc", "gone"]).get(machine.OTHER), None, "a container without a cgroup")
    shutil.rmtree(files / "computer")
    same(set(computer.read([])), {"at"}, "a computer without these files")

    samples = [{"machine": {"at": at, machine.OTHER: other}}
               for at, other in ((5, 9), (11, 1), (12, 3), (13, 8), (25, 7))]
    samples.append({"machine": {"at": 14}})
    phases = machine.by_phase(samples, {"steady": 10, "burst": 20})
    same(phases, {"steady": {machine.OTHER: {"median": 3, "max": 8}},
                  "burst": {machine.OTHER: {"median": 7, "max": 7}}}, "the figures by phase")
    # The median of other work in the steady phase is 3 processors.
    for flushes, processors, wanted in (
            ([1.0, None], 12, False), ([1.0, 5.1], 12, True), ([5.0, 5.0], 12, False),
            ([1.0], 11, True), ([], 12, False)):
        same(machine.busy(phases, flushes, processors), wanted,
             f"busy with flushes {flushes} on {processors} processors")

    # The other work of each interval after the first reading, and how the wait ends.
    for others, limit, wanted in (([0] * 12, 300, (True, 60)),
                                  ([0] * 11 + [2] + [0] * 12, 300, (True, 120)),
                                  ([2] * 12, 60, (False, 60)), ([None], 300, (None, 5))):
        same(waited_for(others, limit), wanted, f"waiting with {others[:3]}")


def waited_for(others, limit):
    """By a clock that only sleeping moves, on eight processors."""
    clock, found = [0.0], iter(others)

    def sleep(seconds):
        clock[0] += seconds

    def read():
        other = next(found) if clock[0] else None
        return {} if other is None else {machine.OTHER: other}

    return machine.wait_quiet(limit, read, 8, lambda: clock[0], sleep)
