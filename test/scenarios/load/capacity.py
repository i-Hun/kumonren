#!/usr/bin/env python3
"""How many turns a second one hub and several hubs carry, and whether more carry more.

Runs run.py with a growing load until a run misses its limits, first with one hub,
then with the next number. Each hub has the same share of processors. The answer
is the most that a run carried within all limits and rules.

For a computer that does nothing else. It has to hold the hubs, the engines,
PostgreSQL and the synthetic people: 32 processors and 64 GiB for the defaults,
and a disk like the one of your database. A run takes about 15 minutes, all of
them some hours:

    python3 test/scenarios/load/capacity.py --hubs 1 2 --report capacity.json

A run that is INVALID says that the synthetic side was too late, not the hub.
"""

import argparse
import json
import math
import subprocess
import sys
import tempfile
from pathlib import Path

from company import PROFILES

RUN = Path(__file__).with_name("run.py")


def climb(attempt, start, step, most):
    """The highest rate that passed and all attempts. `attempt` gives the verdict and the
    measured turns a second."""
    rate, tried = start, []
    while rate <= most:
        verdict, turns = attempt(rate)
        tried.append({"rate": round(rate, 3), "verdict": verdict, "turns a second": turns})
        if verdict != "PASSED":
            break
        rate *= step
    passed = [one for one in tried if one["verdict"] == "PASSED"]
    return (passed[-1] if passed else None), tried


def verdict_of(results):
    """PASSED when each larger number of hubs carried more than the one before."""
    best = [one["best"] and one["best"]["turns a second"] for one in results]
    if any(one["tried"][-1]["verdict"] not in ("PASSED", "FAILED") for one in results):
        return "INVALID"
    if None in best:
        return "FAILED"
    if any(one["tried"][-1]["verdict"] == "PASSED" for one in results[:-1]):
        return "INVALID"  # Its limit was not reached, so there is nothing to compare.
    return "PASSED" if all(a < b for a, b in zip(best, best[1:])) else "FAILED"


def measured(arguments, hubs, rate):
    profile = PROFILES[arguments.profile]
    # Enough engines at every rate: this measures the hubs.
    engines = math.ceil(profile.engines * max(1, rate) * arguments.engine_share)
    with tempfile.TemporaryDirectory() as directory:
        report = Path(directory) / "report.json"
        command = [sys.executable, str(RUN), "--profile", arguments.profile, "--hubs", str(hubs),
                   "--rate", str(rate), "--engines", str(engines), "--report", str(report),
                   "--wait-quiet", "15"]
        if arguments.minutes:
            command += ["--minutes", str(arguments.minutes)]
        print(f"== {hubs} hubs, {rate:g} times the turns, {engines} engines", flush=True)
        subprocess.run(command, check=False)
        if not report.exists():
            return "NO REPORT", None
        found = json.loads(report.read_text())
    # `on a busy computer` stays a part of the verdict: such a run proves nothing.
    return found["verdict"], found["counts"]["steady turns done a second"]


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    gated = [name for name, profile in PROFILES.items() if profile.gates_latency]
    parser.add_argument("--profile", choices=sorted(gated), default="thousand")
    parser.add_argument("--hubs", type=int, nargs="+", default=[1, 2])
    parser.add_argument("--start", type=float, default=1, help="the first load, times the profile")
    parser.add_argument("--step", type=float, default=1.25)
    parser.add_argument("--most", type=float, default=40)
    parser.add_argument("--minutes", type=float, help="of the steady phase of a run")
    parser.add_argument("--engine-share", type=float, default=1.5,
                        help="times the engines that the profile has for its turns")
    parser.add_argument("--report", metavar="FILE", help="write everything as JSON")
    parser.add_argument("--self-check", action="store_true", help="without Docker")
    arguments = parser.parse_args()
    if arguments.self_check:
        self_check()
        return 0
    if arguments.step <= 1:
        parser.error("--step has to be above 1")
    results = []
    for hubs in sorted(arguments.hubs):
        best, tried = climb(lambda rate, hubs=hubs: measured(arguments, hubs, rate),
                            arguments.start, arguments.step, arguments.most)
        results.append({"hubs": hubs, "best": best, "tried": tried})
        # After each number: the run may be stopped half way.
        if arguments.report:
            profile = PROFILES[arguments.profile]
            Path(arguments.report).write_text(json.dumps(
                {"profile": arguments.profile, "hub_cpus": profile.hub_cpus,
                 "results": results, "verdict": verdict_of(results)}, indent=1) + "\n")
    for one in results:
        best = one["best"]
        print(f"{one['hubs']} hubs: " + (
            f"{best['turns a second']} turns a second" if best else "missed the first load"))
    print(verdict_of(results))
    return {"PASSED": 0, "FAILED": 1}.get(verdict_of(results), 2)


def self_check():
    def limited(limit):
        return lambda rate: ("PASSED" if rate <= limit else "FAILED", rate * 2)

    best, tried = climb(limited(3), 1, 2, 40)
    assert best["turns a second"] == 4 and [one["verdict"] for one in tried] == [
        "PASSED", "PASSED", "FAILED"]
    assert climb(limited(0.5), 1, 2, 40)[0] is None
    assert len(climb(limited(99), 1, 2, 4)[1]) == 3

    def results(*limits, most=40):
        return [dict(zip(("best", "tried"), climb(limited(limit), 1, 2, most)))
                for limit in limits]

    assert verdict_of(results(3, 9)) == "PASSED"
    assert verdict_of(results(9, 9)) == "FAILED"
    assert verdict_of(results(0.5, 9)) == "FAILED"
    # One hub never met its limit.
    assert verdict_of(results(99, 99, most=4)) == "INVALID"
    late, tried = climb(lambda rate: ("INVALID", 1), 1, 2, 4)
    assert verdict_of([{"best": late, "tried": tried}]) == "INVALID"
    print("capacity: ok")


if __name__ == "__main__":
    sys.exit(main())
