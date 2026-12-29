#!/usr/bin/env python3
"""The search of a running hub measured against the threshold in run.py.

Usage: KUMONREN_TOKEN=... hub.py quality|latency [--rebuild COMMAND] [--url URL]
                              [--queries N] [--concurrency N] [--json]

It measures whatever engine the hub is set to, with its reranker, its rights
checks and its reads of the records. The hub must be a disposable one, because
the records stay: 200 for quality, 10,000 (pad in run.py) for latency. A second
run on the same hub adds nothing. COMMAND is the operator command
`rebuild-memory-index` of that hub; the measurement begins when it has ended. A
hub without a search engine has no such index: leave it out.

quality: the 50 questions, one at a time. latency: 500 queries, 4 at a time. A
failed query counts as slower than any bound.
"""

import argparse
import json
import math
import os
import shlex
import subprocess
import sys
import time
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from http.client import HTTPException

from hindsight import cpu_model
from run import TOP, check, load, pad, percentile, summary


class Hub:
    def __init__(self, url, token):
        self.url = url.rstrip("/") + "/api/v1/memories"
        self.headers = {"Authorization": f"Bearer {token}", "Content-Type": "application/json"}

    def post(self, path, body, key=None):
        headers = self.headers | ({"Idempotency-Key": key} if key else {})
        request = urllib.request.Request(self.url + path, json.dumps(body).encode(), headers)
        with urllib.request.urlopen(request, timeout=60) as response:
            return json.loads(response.read())

    def add(self, record):
        return self.post("", {"text": record["text"]}, f"recall-{record['id']}")["id"]

    def search(self, question):
        """Ids of the hub, best first, and the time in ms."""
        start = time.perf_counter()
        found = self.post("/search", {"query": question})["memories"]
        return [memory["id"] for memory in found], (time.perf_counter() - start) * 1000


def quality(hub, questions, names):
    hub.search(questions[0]["question"])  # warm-up, not measured
    answers = [hub.search(q["question"]) for q in questions]
    ranked = [[names.get(key, key) for key in ids][:TOP] for ids, _ in answers]
    return summary("hub", questions, ranked, [ms for _, ms in answers])


def latency(hub, questions, count, concurrency):
    def timed(number):
        try:
            return hub.search(questions[number % len(questions)]["question"])[1], None
        except (OSError, HTTPException, ValueError, KeyError) as error:
            return math.inf, str(error)

    hub.search(questions[0]["question"])  # warm-up, not measured
    before = os.getloadavg()
    with ThreadPoolExecutor(concurrency) as pool:
        done = list(pool.map(timed, range(count)))
    ranks = {f"p{p}": percentile([ms for ms, _ in done], p) for p in (50, 95)}
    errors = [error for _, error in done if error]
    return {
        "queries": count,
        "concurrency": concurrency,
        "latency_ms": {p: round(ms) if ms < math.inf else None for p, ms in ranks.items()},
        "errors": len(errors),
        "first_error": errors[0] if errors else None,
        "loadavg_before": before,
        "loadavg": os.getloadavg(),
    }


def rebuild(command):
    """What the command said last, and how many seconds it took."""
    start = time.monotonic()
    done = subprocess.run(shlex.split(command), capture_output=True, text=True)
    if done.returncode:
        raise SystemExit(f"not rebuilt: {(done.stdout + done.stderr).strip()[-500:]}")
    return done.stdout.strip().splitlines()[-1], round(time.monotonic() - start)


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("command", choices=("quality", "latency"))
    parser.add_argument("--rebuild", help="command that rebuilds the index of the engine")
    parser.add_argument("--url", default="http://127.0.0.1:4000")
    parser.add_argument("--queries", type=int, default=500)
    parser.add_argument("--concurrency", type=int, default=4)
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()
    if args.queries < 1 or args.concurrency < 1:
        parser.error("--queries and --concurrency are at least 1")
    records, questions = load()
    problems = check(records, questions)
    if problems:
        raise SystemExit("\n".join(problems))
    if args.command == "latency":
        records = pad(records)
    hub = Hub(args.url, os.environ["KUMONREN_TOKEN"])
    try:
        with ThreadPoolExecutor(8) as pool:
            names = dict(zip(pool.map(hub.add, records), (r["id"] for r in records)))
        index, seconds = rebuild(args.rebuild) if args.rebuild else ("no engine", 0)
        if args.command == "quality":
            result = quality(hub, questions, names)
        else:
            result = latency(hub, questions, args.queries, args.concurrency)
    except (OSError, HTTPException, ValueError) as error:
        raise SystemExit(f"the hub: {error}") from error
    result |= {"index": index, "rebuild_seconds": seconds, "cpu": cpu_model()}
    if args.json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        for name, value in result.items():
            if name != "questions":
                print(f"{name}: {value}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
