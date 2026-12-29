#!/usr/bin/env python3
"""Run from the repository root after (cd apps/engine && gleam export erlang-shipment).

python3 test/scenarios/turn_workers/run.py [--local] [concurrency|handoff|timeout|rss|signals ...]
Default: Linux Docker, the exported entrypoint as PID 1, 512 MiB per engine.
--local: same shipment as a child process, no cgroup limit. No provider or DB.
"""

import argparse
import signal
import subprocess
import time

from signals import signals
from stack import Hub, check, engine


def concurrency(local):
    with Hub(["first", "second", "third"]) as hub:
        first = hub.hold("model-calls", "first")
        second = hub.hold("model-calls", "second")
        with engine(hub, 2, local) as node:
            node.until(lambda: ("first", "model-1") in hub.models, "first model call")
            node.until(lambda: ("second", "model-1") in hub.models, "second model while first blocked")
            # Keep both slots full across a whole idle polling interval.
            time.sleep(1.2)
            check(len(hub.claims) == 2, f"claimed at capacity: {hub.models}")
            second.set()
            node.until(lambda: "second" in hub.finished, "second finish while first blocked")
            node.until(lambda: "third" in hub.finished, "reuse of second slot")
            check(hub.finished == ["second", "third"], f"wrong finish order: {hub.finished}")
            first.set()
            node.until(lambda: "first" in hub.finished, "first finish")
            check(hub.finished == ["second", "third", "first"], "duplicate finish")


def recover(local, *, blocked):
    with Hub(["job"], output="receipt", lease=4 if blocked else 30, shared=True) as hub:
        command = hub.hold("commands", "job")
        with engine(hub, 2, local) as old:
            old.until(lambda: hub.commands, "launcher command")
            claims = list(hub.claims)
            started = time.monotonic()
            old.term()
            if not blocked:
                # The idle sibling would otherwise poll again during this command.
                try:
                    old.process.wait(timeout=1.3)
                except subprocess.TimeoutExpired:
                    command.set()
                else:
                    raise AssertionError("SIGTERM ended the engine during the command")
            status = old.process.wait(timeout=23 if blocked else 6)
            elapsed = time.monotonic() - started
            hub.raise_errors()
            check(status != 0, "SIGTERM exit was successful")
            check(hub.claims == claims, "new claim after SIGTERM")
            check(not hub.finished and hub.models == [("job", "model-1")], "old engine continued")
            expiry = hub.expiry["job"]
            events = hub.history["job"]
            if blocked:
                check(19.5 <= elapsed < 23, f"wrong drain deadline: {elapsed:.2f} s")
                check(not hub.releases, "released a command with unknown outcome")
                check(events[-1]["kind"] == "started", "recorded a result without a reply")
                with hub.lock:
                    hub.history["waiting"] = []
                    hub.queue.append("waiting")
            else:
                check(hub.releases == ["job"], f"expected one release, got {hub.releases}")
                check(events[-1]["content"] == "receipt\n[exit code 0]", "lost tool reply")
            print(f"SIGTERM: exit {status} after {elapsed:.2f} s", flush=True)

        # The replacement polls normally. Only release or expiry can restore
        # eligibility, measured against the last renewal, not the initial lease.
        with engine(hub, 1, local) as new:
            new.until(lambda: hub.finished, "new engine finishes the same turn")
            if blocked:
                check(time.monotonic() >= expiry, "reclaimed before expiry")
            else:
                check(time.monotonic() < expiry, "handoff waited for expiry")
            check(hub.finished == ["job"], "duplicate finish")
            check(hub.commands == ["job"], "repeated command")
            check(hub.models == [("job", "model-1"), ("job", "model-2")], "repeated model call")
            results = [e["content"] for e in events if e["kind"] == "tool_result"]
            check(len(results) == 1 and results[0], "missing or duplicate result")
            if blocked:
                check("receipt" not in results[0], "recovered a reply that never arrived")
                check(events[3]["kind"] == "started" and events[4]["kind"] == "tool_result",
                      "missing result for the interrupted dispatch")
                new.until(hub.waiting.is_set, "successor blocked after recovery")
                check(hub.running == {"job"} and hub.commands == ["job"],
                      "successor overlapped a command of the dead engine")
                command.set()
                new.until(lambda: hub.finished == ["job", "waiting"], "successor after quiescence")
                check(hub.commands == ["job", "waiting"], "unexpected dispatch after recovery")


def handoff(local):
    recover(local, blocked=False)


def timeout(local):
    recover(local, blocked=True)


def rss(local):
    # Fixed total work. Hold both launcher replies until every slot is busy;
    # VmHWM includes the decode and trimming peaks even between HTTP requests.
    output = "x" * 200_000  # the launcher's limit for one command
    turns = [f"turn-{number:02}" for number in range(16)]
    rounds = 12
    # One worker, and the default of an installation.
    for workers in (1, 16):
        with Hub(turns, output=output, rounds=rounds) as hub:
            gates = [hub.hold("commands", turn) for turn in turns]
            with engine(hub, workers, local) as node:
                node.until(lambda: len(hub.commands) >= workers, f"{workers} concurrent commands")
                check(len(hub.claims) == workers, "wrong number of occupied slots")
                for gate in gates:
                    gate.set()
                node.until(lambda: len(hub.finished) == len(turns), "all large results processed",
                           seconds=60)
                check(sorted(hub.finished) == turns, "missing or repeated finish")
                for turn, journal in hub.history.items():
                    check(hub.commands.count(turn) == rounds, "missing or repeated command")
                    results = [e["content"] for e in journal if e["kind"] == "tool_result"]
                    check(len(results) == rounds, "missing or repeated result")
                    for text in results:
                        check(text.startswith("x" * 1024) and "bytes left out" in text, "bad large result")
                peak = int(node.status()["VmHWM"].split()[0])
                print(f"workers={workers} replies={len(hub.commands)}x{len(output)} bytes "
                      f"peak BEAM RSS={peak} KiB", flush=True)
                check(peak < 512 * 1024, "peak RSS exceeds 512 MiB")


def terminate(signum, frame):
    # Unwind the active context managers even if the runner itself is stopped.
    raise SystemExit(128 + signum)


def main():
    scenarios = {test.__name__: test for test in (concurrency, handoff, timeout, rss, signals)}
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--local", action="store_true", help="run without Docker or memory limit")
    parser.add_argument("scenarios", nargs="*", metavar="SCENARIO")
    args = parser.parse_args()
    signal.signal(signal.SIGTERM, terminate)
    for name in args.scenarios or scenarios:
        if name not in scenarios:
            parser.error(f"choose from {', '.join(scenarios)}")
        started = time.monotonic()
        scenarios[name](args.local)
        print(f"{name}: ok, {time.monotonic() - started:.2f} s", flush=True)


if __name__ == "__main__":
    main()
