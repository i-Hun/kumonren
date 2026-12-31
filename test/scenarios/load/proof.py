"""Report timings against the profile limits and checks in judge.py."""

import math
import os
import platform
import re
from collections import Counter, defaultdict
from dataclasses import asdict, dataclass

import judge as rules
import machine
import stack as stacks
from script import scripted_seconds


@dataclass(frozen=True)
class Limits:
    """Seconds at p95 and p99 in the steady phase."""

    page: tuple = (0.3, 1)
    message: tuple = (0.3, 1)
    stop: tuple = (0.3, 1)
    sign_in: tuple = (1, 2)
    engine_wait: tuple = (2, 5)
    event: tuple = (1, 2)
    overhead: tuple = (5, 10)
    above_p99: float = 5  # A page or a message above the limit.
    recovery: float = 300
    failed_requests: float = 0.001
    lag_p95: float = 0.1  # Of the runner and the peers. Above it the run says nothing.


def percentile(values, percent):
    """The nearest rank."""
    ordered = sorted(values)
    return ordered[max(0, math.ceil(len(ordered) * percent / 100) - 1)]


def peaks(samples):
    """The most that each service used at one moment."""
    most = defaultdict(lambda: defaultdict(float))
    waits = Counter()
    for sample in samples:
        for name, used in sample["services"].items():
            for key, value in used.items():
                most[name][key] = max(most[name][key], value)
        for row in sample["activity"]:
            key = f"{row['state']} {row['wait']}"
            waits[key] = max(waits[key], row["sessions"])
    return {"services": most, "database sessions": waits,
            "load of the computer": max((sample["load"] for sample in samples), default=None)}


def host():
    def first(path, pattern):
        try:
            with open(path) as file:
                found = re.search(pattern, file.read(), re.MULTILINE)
        except OSError:
            return None
        return found and found[1]

    return {"cpu": first("/proc/cpuinfo", r"^model name\s*: (.*)$") or platform.machine(),
            "processors": os.cpu_count(),
            "memory_kb": int(first("/proc/meminfo", r"^MemTotal:\s*(\d+)") or 0),
            "kernel": platform.release()}


def line(name, values, wanted, gates):
    """One row of the table. `wanted` maps a percentile to its limit."""
    row = {"metric": name, "count": len(values), "limits": wanted, "gates": gates and bool(wanted)}
    if values:
        row |= {f"p{percent}": percentile(values, percent) for percent in (50, 95, 99)}
        row["max"] = max(values)
    row["ok"] = bool(values) and all(row[key] <= limit for key, limit in wanted.items())
    return row


def latencies(crowd, turns, killed, profile, limits):
    steady = lambda kind: crowd.samples["steady", kind]
    both = lambda limit: {"p95": limit[0], "p99": limit[1]}
    rows = [(marker, row) for marker, row in turns.items()
            if crowd_phase(crowd, marker) == "steady" and row["claimed_at"]]
    waits = [row["claimed_at"] - row["accepted_at"] for _, row in rows]
    kinds = {turn.marker: turn.kind for turn in crowd.turns}
    # The whole turn, the wait for an engine too.
    overhead = [
        row["final_at"] - row["accepted_at"]
        - scripted_seconds(kinds[marker], row["starts"])
        for marker, row in rows if row["state"] == "done" and marker not in killed]
    gates = profile.gates_latency
    table = [
        line("page", steady("page"), both(limits.page), gates),
        line("message", steady("message"), both(limits.message), gates),
        line("stop", steady("stop"), both(limits.stop), gates),
        line("memory read", steady("memory read"), both(limits.page), gates),
        line("memory write", steady("memory write"), both(limits.message), gates),
        line("return from sign-in", crowd.samples["sign-in", "return from sign-in"],
             both(limits.sign_in), gates),
        line("wait for an engine", waits, both(limits.engine_wait), gates),
        line("event to its reader", steady("event"), both(limits.event), gates),
        line("event to its reader after a resumed stream",
             steady("event after a resumed stream"), {}, gates),
        line("message, with its retries", steady("message, with its retries"), {}, gates),
        line("turn beyond its script", overhead, both(limits.overhead), gates)]
    for kind in ("page", "message", "stop", "memory read", "memory write"):
        values = [value for phase in ("burst", "recovery") for value in crowd.samples[phase, kind]]
        # In a minute perhaps nobody stops a turn or reads their records.
        wanted = {"p99": limits.above_p99} if values or kind in ("page", "message") else {}
        table.append(line(f"{kind}, above the limit", values, wanted, gates))
    return table


def steady_phase(crowd):
    return tuple(crowd.phases.get(phase, math.inf) for phase in ("steady", "burst"))


def lags(crowd, peers, limits):
    """The delay of the synthetic side itself in the steady phase."""
    began, ended = steady_phase(crowd)
    rows = {"runner": crowd.samples["steady", "runner lag"]} | {
        name: [late for at, late in stats["lag"] if began <= at < ended]
        for name, stats in peers.items()}
    return [line(f"own lag, {name}", values, {"p95": limits.lag_p95}, False)
            for name, values in rows.items()]


def crowd_phase(crowd, marker):
    if not hasattr(crowd, "phase_of"):
        crowd.phase_of = {turn.marker: turn.phase for turn in crowd.turns}
    return crowd.phase_of[marker]


def report(stack, profile, limits, facts):
    crowd = facts["crowd"]
    # Before the questions of this report add their own.
    statements, calls = stack.statements(), stack.statement_calls()
    judge = rules.Judge(crowd.turns, crowd.wrong)
    peers = {name: stack.peer_stats(name) for name in stacks.PEERS}
    provider, launcher = peers["provider"], peers["launcher"]
    turns, killed, stopped = judge.turns(stack.rows(rules.TURNS), facts["killed_at"])
    if len(killed) > profile.concurrency:
        judge.broken(rules.ENGINES, f"one engine held {len(killed)} turns")
    money = judge.money(stack.rows(rules.REQUESTS), turns, killed, stopped, provider)
    totals = stack.share_totals()
    judge.budget(stack.rows(rules.budgets(totals))[0])
    judge.stops(turns, profile.stops)
    judge.skipped(crowd.skipped["steady"],
                  sum(turn.phase == "steady" for turn in crowd.turns) + crowd.skipped["steady"])
    judge.boards(stack.rows("select board_id, title, review_required from tasks.task"), turns, killed)
    began, ended = steady_phase(crowd)
    without, withdrawn = judge.admissions(turns, launcher["lost"], lambda at: began <= at < ended)
    judge.sandboxes(turns, killed | stopped, launcher, without, killed)
    judge.streams(crowd.streams)
    judge.memories(stack.rows(rules.MEMORIES), crowd.memories.memos)
    judge.lookups(turns, killed | stopped, peers["tools"]["calls"], set(provider["looked_up"]))
    if facts["hub_end"]:
        judge.broken(rules.HUB, facts["hub_end"])

    normal = [phase for phase in crowd.phases if phase not in ("burst", "recovery")]
    # An admission that was lost in the steady phase is a request that failed.
    asked = sum(crowd.requests[phase] for phase in normal) + withdrawn
    failed = sum(crowd.errors[phase] for phase in normal) + withdrawn
    if failed > asked * limits.failed_requests:
        judge.broken(rules.ERRORS, f"{failed} of {asked} up to the limit")
    if above := crowd.errors["burst"] + crowd.errors["recovery"]:
        judge.broken(rules.ERRORS, f"{above} above the limit that are no 503")
    if facts["recovery_seconds"] is None:
        judge.broken(rules.RECOVERY, f"not within {limits.recovery:.0f} s")
    if not facts["drained"]:
        judge.broken(rules.FAILED, "turns were still open at the end")
    alive, wanted = len(stack.containers("engine")), profile.engines - bool(facts["killed_at"])
    if alive != wanted:
        judge.broken(rules.ENGINES, f"{alive} engines run at the end, not {wanted}")

    late = lags(crowd, peers, limits)
    valid = all(row["ok"] for row in late if row["count"])
    table = latencies(crowd, turns, killed, profile, limits)
    missed = [row["metric"] for row in table if row["gates"] and not row["ok"]]
    correct = not any(judge.rules.values())
    if profile.gates_latency:
        verdict = "INVALID" if not valid else "PASSED" if correct and not missed else "FAILED"
    else:
        # The rules hold on a slow computer too, and no time counts there.
        verdict = "PASSED" if correct else "FAILED"
    computer = machine.by_phase(facts["samples"], crowd.phases)
    flushes = facts["flush_ms"]
    busy = machine.busy(computer, flushes.values(), os.cpu_count())
    if busy and verdict != "INVALID":
        verdict += " on a busy computer"
    done = sum(turn.phase == "steady" and turns.get(turn.marker, {}).get("state") == "done"
               for turn in crowd.turns)
    over = sum(row["state"] in ("done", "stopped", "failed") for row in turns.values())
    return {
        "verdict": verdict, "valid": valid, "measured code": stack.measured,
        "profile": asdict(profile), "limits": asdict(limits), "host": host(),
        "computer": {"flush of the disk, ms": flushes, "phases": computer, "busy": busy},
        "latencies": table, "lags": late, "missed": missed if valid else None,
        "rules": judge.rules, "apart": judge.apart,
        "counts": {
            "turns": dict(Counter(f"{turn.kind}, {turn.phase}" for turn in crowd.turns)),
            "steady turns done a second": round(done / max(1, ended - began), 2),
            "states": dict(Counter(row["state"] for row in turns.values())),
            "signed in": len(crowd.online), "requests": dict(crowd.requests),
            "refused with 503": dict(crowd.refused), "errors": dict(crowd.errors),
            "turns not asked, everybody was busy": dict(crowd.skipped),
            "share totals": "checked" if totals else "not in this source",
            "connections": crowd.hub.opened, **money, **crowd.checks,
            "streams": dict(crowd.streams), "admissions lost while steady": withdrawn,
            "statements for each ended turn": round(calls / over, 1) if over else None},
        "error samples": crowd.error_samples, "error texts": crowd.error_texts,
        "recovery_seconds": facts["recovery_seconds"],
        "queue_empty_seconds": facts["queue_empty_seconds"],
        "killed_at": facts["killed_at"], "phases": crowd.phases,
        "provider": {key: provider[key] for key in ("calls", "busy_peak", "repeated")},
        "launcher": {key: launcher[key] for key in (
            "awake", "awake_peak", "callback_failures", "slowest_callback")}
        | {"admissions lost": len(launcher["lost"])},
        "peaks": peaks(facts["samples"]), "samples": facts["samples"],
        "statements": statements,
    }
