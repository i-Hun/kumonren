#!/usr/bin/env python3
"""A company of several thousand people for some minutes, and the proof afterwards.

See company.py for the load profiles and proof.py for the limits. Needs Docker,
OpenSSL and Python 3.12. `--self-check` tests the synthetic side without Docker.
"""

import argparse
import asyncio
import json
import os
import resource
import sys
import tempfile
import time
from dataclasses import replace
from pathlib import Path

import machine
import proof
import stack as stacks
import wire
from company import PROFILES, old_names, until
from people import Crowd
from self_check import self_check

RECOVERY_SECONDS = 300
DRAIN_SECONDS = 300
SAMPLE_SECONDS = 5
HUB_SECONDS = 2
EXIT = {"PASSED": 0, "FAILED": 1, "INVALID": 2}


async def sampler(stack, samples):
    while True:
        began = time.monotonic()
        try:
            samples.append(await asyncio.to_thread(stack.sample))
        except RuntimeError as error:
            print(f"no sample: {error}", file=sys.stderr)
        await asyncio.sleep(max(0, SAMPLE_SECONDS - (time.monotonic() - began)))


async def recovered(stack, limit):
    """Seconds from the end of the burst until engines take new turns in time again."""
    began = time.monotonic()
    while (passed := time.monotonic() - began) < RECOVERY_SECONDS:
        waits = await asyncio.to_thread(stack.recent_waits)
        if waits and proof.percentile(waits, 95) <= limit:
            return passed
        await asyncio.sleep(SAMPLE_SECONDS)
    return None


async def queue_empty(stack, facts):
    """Notes how long after the end of the burst no turn waited for an engine any more."""
    began = time.monotonic()
    while await asyncio.to_thread(stack.waiting):
        await asyncio.sleep(SAMPLE_SECONDS)
    facts["queue_empty_seconds"] = time.monotonic() - began


async def drained(stack, crowd):
    """Until no turn is open, and a little longer for the money and the sandboxes."""
    deadline = time.monotonic() + DRAIN_SECONDS
    grace = None
    while time.monotonic() < deadline:
        left = await asyncio.to_thread(stack.unfinished)
        if left["turns"] == 0 and not crowd.open_turns():
            grace = grace or time.monotonic() + 30
            if not (left["requests"] or left["sandboxes"]) or time.monotonic() > grace:
                return True
        await asyncio.sleep(2)
    return False


async def hub_end(stack):
    """Waits until the hub is gone and returns why."""
    while True:
        try:
            if reason := await asyncio.to_thread(stack.hub_end):
                return reason
        except RuntimeError as error:
            print(f"no state of the hub: {error}", file=sys.stderr)
        await asyncio.sleep(HUB_SECONDS)


async def load(stack, profile, limits, facts):
    """The course of the run, or its part until the hub is gone."""
    crowd = Crowd(wire.Client("127.0.0.1", stacks.HUB_PORT), profile,
                  stack.settings["KUMONREN_TOKEN"], old_names(profile))
    facts["crowd"] = crowd
    sampling = asyncio.create_task(sampler(stack, facts["samples"]))
    steps = asyncio.create_task(course(stack, crowd, profile, limits, facts))
    watch = asyncio.create_task(hub_end(stack))
    try:
        await asyncio.wait((steps, watch), return_when=asyncio.FIRST_COMPLETED)
        # A step may fail because of the hub before the watch has seen that it is gone.
        if watch.done() or steps.exception():
            facts["hub_end"] = watch.result() if watch.done() else stack.hub_end()
        if facts["hub_end"]:
            say(f"the hub is gone: {facts['hub_end']}")
        else:
            await steps
    finally:
        for task in (steps, watch, sampling):
            task.cancel()
        await asyncio.gather(steps, watch, sampling, return_exceptions=True)
        await crowd.end()


async def course(stack, crowd, profile, limits, facts):
    say(f"sign-in of {profile.online} people")
    await crowd.sign_in()
    await asyncio.to_thread(stack.spread_confirmations)

    say(f"steady load for {profile.steady:.0f} s")
    crowd.enter("steady", profile.turns)
    crowd.begin()
    await asyncio.sleep(profile.steady)

    say(f"{profile.burst:g} times the turns for {profile.burst_seconds:.0f} s")
    crowd.enter("burst", profile.turns * profile.burst)
    end = asyncio.get_running_loop().time() + profile.burst_seconds
    await asyncio.sleep(profile.burst_seconds / 2)
    facts["killed_at"] = await asyncio.to_thread(stack.kill_engine)
    say("one engine is killed")
    await until(end)

    crowd.enter("recovery", profile.turns)
    crowd.spawn(queue_empty(stack, facts))
    facts["recovery_seconds"] = await recovered(stack, limits.engine_wait[0])
    say(f"recovery: {facts['recovery_seconds']}")

    crowd.enter("drain", 0)
    facts["drained"] = await drained(stack, crowd)
    say(f"drained: {facts['drained']}")


def say(text):
    print(f"{time.strftime('%H:%M:%S')} {text}", flush=True)


def wait_quiet(minutes):
    """Before the build: other work would slow it down and then the run."""
    computer = machine.Machine()
    say(f"waiting at most {minutes:g} minutes until the computer is quiet")
    quiet, waited = machine.wait_quiet(minutes * 60, lambda: computer.read([]), os.cpu_count())
    if not quiet:
        reason = "no host metrics" if quiet is None else "host still busy"
        raise SystemExit(f"{reason} after {waited:.0f} s; no stack started")
    say(f"quiet after {waited:.0f} s")


def show_computer(computer):
    for when, value in computer["flush of the disk, ms"].items():
        print(f"flush of the disk, ms, {when}: {'-' if value is None else value}")
    for phase, figures in computer["phases"].items():
        for name, found in figures.items():
            print(f"{phase:<9}{name}: median {found['median']:g}, max {found['max']:g}")


def show(report):
    cell = lambda value: "-" if value is None else f"{value:.3f}"
    print(f"\nmeasured code: {report['measured code']}")
    print(f"\n{'seconds':<44}{'count':>8}{'p50':>9}{'p95':>9}{'p99':>9}{'max':>9}  limit")
    late = not report["valid"]
    for row in [*report["latencies"], *report["lags"]]:
        limits = ", ".join(f"{key} {limit:g}" for key, limit in row["limits"].items())
        judged = row in report["lags"] or not late
        verdict = ("" if not limits else "not judged" if not judged else "ok" if row["ok"]
                   else "MISSED" if row["gates"] else "no data" if not row["count"]
                   else "TOO LATE" if row in report["lags"] else "missed, not a gate")
        print(f"{row['metric']:<44}{row['count']:>8}"
              + "".join(f"{cell(row.get(key)):>9}" for key in ("p50", "p95", "p99", "max"))
              + f"  {limits}  {verdict}".rstrip())
    print()
    for rule, broken in report["rules"].items():
        print(f"{'MISSED' if broken else 'ok':<7}{rule}")
        for text in broken[:5]:
            print(f"         {text}")
        if len(broken) > 5:
            print(f"         and {len(broken) - 5} more")
    for name, cases in report["apart"].items():
        print(f"apart  {name}: {len(cases)}")
    print()
    for name, value in report["counts"].items():
        print(f"{name}: {value}")
    print(f"recovery: {report['recovery_seconds']} s")
    print(f"queue empty after: {report['queue_empty_seconds']} s")
    print(f"provider: {report['provider']['calls']} requests, "
          f"{report['provider']['busy_peak']} at once; launcher: {report['launcher']}")
    for error in report["error samples"]:
        of = f", {error['turn']} turn" if error["turn"] else ""
        print(f"error  {error['phase']} +{error['seconds']} s{of}: {error['text']} "
              f"{error['detail']}".rstrip())
    for text, count in report["error texts"].most_common(10):
        print(f"errors {count} times: {text[:120]}")
    for used in report["statements"][:5]:
        print(f"sql    {used['total_ms']} ms and {used['plan_ms']} ms to plan, "
              f"{used['calls']} calls: {used['query'][:90]}")
    for name, used in sorted(report["peaks"]["services"].items()):
        print(f"peak   {name}: {used['cpu']:.0f} % of a processor, the busiest container "
              f"{used['cpu_most']:.0f} %, {used['memory'] / 2**20:.0f} MiB")
    print(f"peak   load of the computer: {report['peaks']['load of the computer']}")
    host = report["host"]
    print(f"host   {host['cpu']}, {host['processors']} processors, "
          f"{host['memory_kb'] / 2**20:.0f} GiB, Linux {host['kernel']}")
    show_computer(report["computer"])
    if late:
        print("warning: the synthetic side was too late, the times say nothing about the hub")
    print(report["verdict"])


def scenario(arguments):
    profile = PROFILES[arguments.profile]
    if arguments.engines:
        profile = replace(profile, engines=arguments.engines)
    if arguments.minutes:
        profile = replace(profile, steady=arguments.minutes * 60)
    if arguments.hubs:
        profile = replace(profile, hubs=arguments.hubs)
    if arguments.rate:
        profile = replace(profile, turns=profile.turns * arguments.rate,
                          page_every=profile.page_every / arguments.rate)
    limits = proof.Limits()
    facts = {"samples": [], "killed_at": None, "recovery_seconds": None, "drained": False,
             "hub_end": None, "queue_empty_seconds": None, "flush_ms": {}}
    if arguments.wait_quiet:
        wait_quiet(arguments.wait_quiet)
    with stacks.Stack(profile, arguments.keep, arguments.source, arguments.replace) as stack:
        facts["flush_ms"]["before the seed"] = stack.flush_ms()
        say("seed")
        stack.seed()
        say("start")
        stack.start()
        asyncio.run(load(stack, profile, limits, facts))
        facts["flush_ms"]["after the drain"] = stack.flush_ms()
        say("proof")
        report = proof.report(stack, profile, limits, facts)
    show(report)
    if arguments.report:
        Path(arguments.report).write_text(json.dumps(report, indent=1, default=str) + "\n")
    # A busy computer changes the words, not the code.
    return EXIT[report["verdict"].split()[0]]


def main():
    # Each person and each reader of a stream has a connection, and the usual limit is 1,024.
    _, most = resource.getrlimit(resource.RLIMIT_NOFILE)
    resource.setrlimit(resource.RLIMIT_NOFILE, (min(most, 65536), most))
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--profile", choices=sorted(PROFILES), default="company")
    parser.add_argument("--keep", action="store_true", help="leave the containers running")
    parser.add_argument("--replace", action="store_true",
                        help="remove the containers of a run that are there")
    parser.add_argument("--source", metavar="DIR", type=Path, default=stacks.ROOT,
                        help="the checkout to build hub, engine and migrate from")
    parser.add_argument("--engines", type=int)
    parser.add_argument("--hubs", type=int, help="that serve together")
    parser.add_argument("--rate", type=float, metavar="TIMES",
                        help="so many times the turns and pages of the profile")
    parser.add_argument("--minutes", type=float, help="of the steady phase")
    parser.add_argument("--wait-quiet", type=float, metavar="MINUTES",
                        help="before the build, at most so long, until little else runs")
    parser.add_argument("--report", metavar="FILE", help="write everything as JSON")
    parser.add_argument("--self-check", action="store_true", help="without Docker")
    arguments = parser.parse_args()
    if arguments.self_check:
        with tempfile.TemporaryDirectory() as directory:
            asyncio.run(asyncio.wait_for(self_check(Path(directory)), 60))
        return 0
    return scenario(arguments)


if __name__ == "__main__":
    sys.exit(main())
