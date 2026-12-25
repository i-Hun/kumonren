#!/usr/bin/env python3
r"""Compares Kumonren with oh-my-pi: the same tasks, model, limits and count.

run.py self-check                 the tasks themselves, without any model
run.py run --agent AGENT ...      one agent through the tasks; costs money
                                  kumonren also takes --profile free|guided

Results: results.csv (one row per attempt). See PR #154 for the full report.
The series profile-free and profile-guided compare the two model profiles of
Kumonren on the prompts of 13c45a1; a later prompt change is not measured.
The checker scores the workspace even if the agent timed out or failed.
Steps count model requests, not tools. Costs include estimates when usage
is missing. Off-peak USD removes the weekday peak multiplier.

Series         Passed  Requests  Tool calls  Seconds  USD at run time  Off-peak USD
omp             33/36       281         273   4843.3         0.421547      0.421547
kumonren-main    33/36       710         753   5808.4         0.489752      0.489752
fixed           36/36       735         774   6158.8         1.034925      0.522871
integrated       9/12       207         210   2762.5         0.397508      0.231254
final           11/12       232         241   1721.1         0.167191      0.167191

Reproduce from the repository root on a dedicated disposable Docker Compose host with
the Kumonren Compose prerequisites. Set DEEPSEEK_API_KEY privately in the
environment and OMP_BINARY to the absolute path of the standalone omp binary.
Do not publish the private logs. Start with the offline checks:

    suite=test/scenarios/compare_agents
    python3 -B -m unittest discover -s "$suite" -p 'test_*.py'
    python3 -B "$suite/run.py" self-check

Paid example (one round per agent; use a fresh output directory each round):

    umask 077
    out=$(mktemp -d)
    mkdir "$out/logs"
    for agent in omp "kumonren --profile free" "kumonren --profile guided"; do
      python3 -B "$suite/run.py" run --agent $agent --logs "$out/logs" \
        --out "$out/${agent##* }.jsonl" --budget-micro 2000000 || break
    done

Append --task interval_bug for a pilot. Check the balance between runs.
Use the current runner for new measurements; historical versions identify
what ran, not a recommendation to use the older meter. Sampling, provider
updates, cache hits and time of day can change the results.
"""

import argparse
import base64
import importlib
import io
import json
import os
import signal
import sys
import tarfile
from contextlib import ExitStack, suppress
from datetime import datetime
from pathlib import Path

import stack
from agents import AGENTS, CheckerFailure, Meter, UnconfirmedStop
from meter import MODEL
from stack import HERE, IMAGE, NETWORK, REPOSITORY, docker

TASKS = [
    "interval_bug", "rename_api", "log_report", "reconcile_csv", "find_regression", "expression_language",
    "backup_rotation", "migrate_schema", "job_queue_race", "big_config", "docs_drift", "merge_conflict",
]
# Exit code 1 is a check that refused, 2 a task that broke, so only 1 is right
# before the solution.
SELF_CHECK = r'''
set -u
mkdir -p "$2/tasks" && base64 --decode | tar --extract --gzip --no-same-owner --directory "$2/tasks" || exit 1
task="python3 -B $2/tasks/$1.py"
$task build "$2/a" && $task build "$2/b" || exit 1
[ "$($task digest "$2/a")" = "$($task digest "$2/b")" ] || { echo "two builds differ"; exit 1; }
before=$($task check "$2/a"); code=$?
[ $code = 1 ] || { echo "the check before the solution ended with $code: $before"; exit 1; }
$task solve "$2/b" || { echo "the solution failed"; exit 1; }
$task check "$2/b" || { echo "the check refused the solution"; exit 1; }
echo "refused before the solution: $before"
'''


def packed():
    """The files of the tasks as text. The user of the image may not be able to read this checkout."""
    data = io.BytesIO()
    with tarfile.open(fileobj=data, mode="w:gz") as archive:
        for path in sorted((HERE / "tasks").glob("*.py")):
            archive.add(path, path.name)
    return base64.b64encode(data.getvalue()).decode()


def self_check():
    stack.build_image()
    files, failed = packed(), []
    for task in TASKS:
        try:
            printed = docker(
                "run", "--rm", "--interactive", "--network", "none", "--cap-drop", "ALL",
                "--security-opt", "no-new-privileges", IMAGE,
                "bash", "-c", f"({SELF_CHECK}) 2>&1 || {{ echo failed; exit 0; }}", "self-check",
                task, "/sandbox", text=files)
        except RuntimeError as error:
            printed = f"{error}\nfailed"
        lines = printed.strip().splitlines()
        if lines[-1:] == ["failed"]:
            failed.append(task)
            print(f"FAILED: {task}: {' '.join(lines[:-1])}")
        else:
            print(f"ok: {task}: {lines[-1]}")
    print(f"compare_agents: {len(failed)} of {len(TASKS)} tasks are broken" if failed else "compare_agents: ok")
    return 1 if failed else 0


def outside(path):
    """Logs hold whole conversations and do not belong into the repository."""
    path = Path(path).resolve()
    if path.is_relative_to(REPOSITORY):
        raise SystemExit(f"{path} is inside the repository")
    return path


def run(options):
    if (options.agent == "kumonren") != (options.profile is not None):
        raise SystemExit("--profile is required for kumonren and refused for any other agent")
    tasks = options.task or TASKS
    if len(set(tasks)) != len(tasks):
        raise SystemExit("duplicate task names are not allowed")
    if not os.environ.get("DEEPSEEK_API_KEY"):
        raise SystemExit("DEEPSEEK_API_KEY is not set")
    kind = AGENTS[options.agent]
    if missing := kind.missing():
        raise SystemExit(missing)
    # A new directory each time, because the files are named after the tasks.
    logs = outside(options.logs) / f"{options.agent}-{datetime.now():%Y%m%d-%H%M%S}"
    try:
        out = open(options.out, "x", encoding="utf-8")
    except FileExistsError:
        raise SystemExit(f"{options.out} exists, results are never written over") from None
    rows = []
    with out, ExitStack() as resources:
        if options.budget_micro <= 0:
            print("stopped: the budget is already used up")
            return 3
        logs.mkdir(mode=0o700, parents=True)
        meter = None
        try:
            stack.build_image()
            create_network()
            resources.callback(table, rows)
            resources.callback(remove_network)
            meter = resources.enter_context(Meter(kind.name, kind.meter_port, options.budget_micro, logs))
            agent = resources.enter_context(kind(meter, logs, options.profile))
            version = agent.version()
        except Exception:
            settle(meter, tasks[0], logs, "infrastructure setup failed")
            return 3
        for task in tasks:
            result = one_task(agent, meter, task, logs)
            if result is None:
                return 3
            row = {"agent": kind.name, "version": version, "model": MODEL, "profile": options.profile,
                   "task": task} | result
            rows.append(row)
            out.write(json.dumps(row, ensure_ascii=False) + "\n")
            out.flush()
            print(f"{task}: {'solved' if row['solved'] else row['reason']}", flush=True)
    return 0


def remove_network():
    # The other agent may still use the network; then its run removes it.
    with suppress(RuntimeError):
        docker("network", "rm", NETWORK)


def create_network():
    with suppress(RuntimeError):
        docker("network", "create", "--internal", NETWORK)
    if docker("network", "inspect", "--format", "{{.Internal}}", NETWORK).strip() != "true":
        raise SystemExit(f"the network {NETWORK} exists and is not internal")


def settle(meter, task, logs, stop):
    """Collect any charges even after a failed attempt, before tearing down the meter."""
    try:
        totals = meter.settled() if meter is not None else {}
    except Exception:
        totals = {}
        stop = "could not settle usage"
    # The budget is a threshold, not a reservation. The last reply can cross it.
    if totals.get("budget_used_up"):
        stop = "the budget was used up"
    elif totals.get("running"):
        stop = "upstream requests are still pending"
    elif not stop and (totals.get("name") != task or totals.get("running") != 0
                       or totals.get("budget_used_up") is not False):
        stop = "incomplete meter totals"
    if stop:
        # A setup failure before meter.open leaves the previous task's numbers.
        partial = {"task": task, "reason": stop, "meter": totals if totals.get("name") == task else {}}
        (logs / "incomplete.json").write_text(json.dumps(partial) + "\n", encoding="utf-8")
        print(f"stopped: {task}: {stop}; not scored", flush=True)
        return None
    return totals


def one_task(agent, meter, task, logs):
    """Only a checker verdict and settled usage can produce a public result."""
    stop = None
    try:
        prompt = importlib.import_module(task).PROMPT
        found = agent.attempt(task, prompt)
    except CheckerFailure as error:
        stop = error.reason
    except UnconfirmedStop:
        stop = "could not confirm the agent stopped"
    except Exception:
        stop = "infrastructure failure"
    mine = settle(meter, task, logs, stop)
    if mine is None:
        return None
    cost = mine.get("cost_micro")
    return {
        "solved": found["solved"], "reason": found["reason"], "end": found["end"], "failure": found["failure"],
        "model_requests": mine.get("requests"), "refused_requests": mine.get("refused"),
        "unfinished_requests": mine.get("running"), "tool_calls": mine.get("tool_calls"),
        "input_tokens": mine.get("prompt_tokens"), "cached_tokens": mine.get("cached_tokens"),
        "output_tokens": mine.get("completion_tokens"), "reasoning_tokens": mine.get("reasoning_tokens"),
        "cost_dollars": None if cost is None else cost / 1e6, "seconds": found["seconds"],
    }


def table(rows):
    columns = ("task", "solved", "end", "model_requests", "tool_calls", "input_tokens", "cached_tokens",
               "output_tokens", "cost_dollars", "seconds")
    titles = ("task", "solved", "end", "requests", "tools", "input", "cached", "output", "dollars", "seconds")
    lines = [titles] + [
        tuple("-" if row[name] is None else f"{row[name]:.4f}" if name == "cost_dollars"
              else {True: "yes", False: "no"}[row[name]] if name == "solved" else str(row[name]) for name in columns)
        for row in rows]
    widths = [max(len(line[index]) for line in lines) for index in range(len(columns))]
    for line in lines:
        print("  ".join(cell.ljust(width) for cell, width in zip(line, widths)).rstrip())
    print(f"solved: {sum(row['solved'] for row in rows)} of {len(rows)}, "
          f"${sum(row['cost_dollars'] or 0 for row in rows):.4f}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("self-check")
    running = commands.add_parser("run")
    running.add_argument("--agent", choices=AGENTS, required=True)
    running.add_argument("--profile", choices=["free", "guided"], help="model profile of kumonren")
    running.add_argument("--task", action="extend", nargs="+", choices=TASKS, metavar="NAME")
    running.add_argument("--logs", required=True, metavar="DIR")
    running.add_argument("--out", required=True, metavar="FILE.jsonl")
    running.add_argument("--budget-micro", type=int, required=True, metavar="N",
                         help="soft stop in microdollars; requests already sent can exceed it")
    options = parser.parse_args()
    # So that `kill` cleans up like Ctrl-C.
    signal.signal(signal.SIGTERM, lambda *_: sys.exit("stopped by a signal"))
    return self_check() if options.command == "self-check" else run(options)


sys.path.append(str(HERE / "tasks"))

if __name__ == "__main__":
    sys.exit(main())
