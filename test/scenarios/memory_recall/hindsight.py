#!/usr/bin/env python3
"""Hindsight measured against the threshold recorded in run.py (issue #70).

Usage: hindsight.py quality|latency [--url URL] [--json]
                    [--embeddings MODEL] [--reranker MODEL]
                    [--total N] [--queries N]

Without --url it runs its own disposable Hindsight container (Docker), in
chunks mode: the LLM provider is `none`, no language model is called. With
--url it measures a server that is already running, whatever that server was
started with. Every run uses a fresh bank and deletes it.

On the 200 records the score is decided by Hindsight's default reranker
(hindsight-ai/hs-rerank-1), which sees all of them, so any `--embeddings` is
expected to rank the same. It can matter only for latency or in a larger bank.
`--reranker` replaces that reranker with another local model.

quality: the 50 questions, one at a time, against the 200 records; score and
latency as in run.py.
latency: 500 queries, concurrency 4, against pad(records), 10,000 by default.
This measures the engine alone, without the hub; hub.py measures through the
hub.
A failed query counts as slower than any bound; a percentile on one is null.
"""

import argparse
import json
import math
import os
import signal
import subprocess
import sys
import time
import urllib.request
import uuid
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
from http.client import HTTPException

from run import check, load, pad, percentile, summary

IMAGE = (
    "ghcr.io/vectorize-io/hindsight-api"
    "@sha256:f757985a97de20a59f4230a398aab003e6742754ee9c7bf11258dc044f076c5b"
)
BATCH = 100
CONCURRENCY = 4
START_TIMEOUT = 1800  # seconds; the own container downloads its models at start
RECALL_TIMEOUT = 1800  # seconds; a large reranker on a busy CPU takes over a minute
MEASURED = "Hindsight recall called directly, without the hub: hub.py measures through it"


class Failed(Exception):
    """A request to Hindsight or a docker command that did not succeed."""


def call(method, url, body=None, timeout=120):
    data = None if body is None else json.dumps(body).encode()
    headers = {"Content-Type": "application/json"}
    request = urllib.request.Request(url, data, headers, method=method)
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            return json.loads(response.read())
    except (OSError, HTTPException, ValueError) as error:
        raise Failed(f"{method} {url}: {error}") from error


def docker(*args, timeout=120):
    try:
        done = subprocess.run(["docker", *args], capture_output=True, text=True, timeout=timeout)
    except (OSError, subprocess.TimeoutExpired) as error:
        raise Failed(f"docker {args[0]}: {error}") from error
    if done.returncode:
        raise Failed(f"docker {args[0]} failed: {done.stderr.strip()}")
    return done.stdout.strip()


def wait_for_health(url, timeout=300, alive=lambda: None):
    """`alive` raises Failed when there is nothing left to wait for."""
    deadline = time.monotonic() + timeout
    while True:
        try:
            return call("GET", f"{url}/health", timeout=10)
        except Failed as error:
            if time.monotonic() > deadline:
                raise Failed(f"Hindsight is not healthy after {timeout} s: {error}") from error
            alive()
            time.sleep(2)


@contextmanager
def server(url, embeddings, reranker):
    """The URL of a healthy Hindsight: the given one, or of a container of our own."""
    if url:
        wait_for_health(url)
        yield url.rstrip("/")
        return
    name = f"memory-recall-{uuid.uuid4().hex}"
    options = ["-e", "HINDSIGHT_API_LLM_PROVIDER=none"]
    if embeddings:
        options += ["-e", f"HINDSIGHT_API_EMBEDDINGS_LOCAL_MODEL={embeddings}"]
    if reranker:
        options += ["-e", "HINDSIGHT_API_RERANKER_PROVIDER=local"]
        options += ["-e", f"HINDSIGHT_API_RERANKER_LOCAL_MODEL={reranker}"]
        # By default it stops after 300 s and returns a partly reranked list without an error.
        options += ["-e", "HINDSIGHT_API_RERANKER_LOCAL_TIMEOUT=0"]
    try:
        publish = ["-p", "127.0.0.1::8888"]
        # The first run pulls the image.
        docker("run", "--rm", "-d", "--name", name, *publish, *options, IMAGE, timeout=1800)
        own = "http://" + docker("port", name, "8888/tcp").splitlines()[0]
        # --rm removes a container that has exited, so `docker port` fails for it.
        wait_for_health(own, START_TIMEOUT, lambda: docker("port", name))
        yield own
    finally:
        subprocess.run(["docker", "rm", "-f", "-v", name], capture_output=True, timeout=60)


@contextmanager
def bank(url, records):
    """A fresh bank holding the records, deleted afterwards."""
    address = f"{url}/v1/default/banks/memory-recall-{uuid.uuid4().hex}"
    call("PUT", address, {})
    try:
        for start in range(0, len(records), BATCH):
            batch = records[start : start + BATCH]
            items = [{"content": r["text"], "document_id": r["id"]} for r in batch]
            call("POST", f"{address}/memories", {"items": items, "async": False}, timeout=900)
            print(f"retained {start + len(batch)}/{len(records)}", file=sys.stderr)
        yield address
    finally:
        try:
            call("DELETE", address, timeout=600)
        except Failed as error:
            print(f"the bank was not deleted: {error}", file=sys.stderr)


def recall(address, query):
    """Document ids of the results in order, and the time the request took in ms."""
    body = {"query": query, "budget": "mid", "max_tokens": 8192}
    start = time.perf_counter()
    reply = call("POST", f"{address}/memories/recall", body, timeout=RECALL_TIMEOUT)
    elapsed = (time.perf_counter() - start) * 1000
    try:
        ids = [result["document_id"] for result in reply["results"]]
    except (KeyError, TypeError) as error:
        raise Failed(f"unexpected recall reply, no {error}") from error
    if not all(ids):
        raise Failed("a recall result has no document_id")
    return list(dict.fromkeys(ids)), elapsed


def quality(url, records, questions):
    with bank(url, records) as address:
        recall(address, questions[0]["question"])  # warm-up, not measured
        answers = [recall(address, q["question"]) for q in questions]
    short = sum(len(ids) < 5 for ids, _ in answers)
    if short > len(questions) / 2:
        raise Failed(f"fewer than 5 distinct records for {short} of {len(questions)} questions")
    ranked = [ids[:5] for ids, _ in answers]
    result = summary("hindsight", questions, ranked, [ms for _, ms in answers])
    return result | {"questions_with_fewer_than_5": short}


def cpu_model():
    with open("/proc/cpuinfo", encoding="utf-8") as info:
        names = [line.split(":", 1)[1].strip() for line in info if line.startswith("model name")]
    return f"{names[0]}, {len(names)} threads" if names else "unknown"


def latency(url, records, questions, total, count):
    padded = pad(records, total)
    queries = [questions[n % len(questions)]["question"] for n in range(count)]
    with bank(url, padded) as address:
        recall(address, queries[0])  # warm-up, not measured

        def timed(query):
            try:
                return recall(address, query)[1], None
            except Failed as error:
                return math.inf, str(error)

        before = os.getloadavg()
        with ThreadPoolExecutor(CONCURRENCY) as pool:
            done = list(pool.map(timed, queries))
        after = os.getloadavg()
    ranks = {f"p{p}": percentile([ms for ms, _ in done], p) for p in (50, 95)}
    errors = [error for _, error in done if error]
    return {
        "engine": "hindsight",
        "measured": MEASURED,
        "records": len(padded),
        "queries": len(queries),
        "concurrency": CONCURRENCY,
        "latency_ms": {p: round(ms, 3) if ms < math.inf else None for p, ms in ranks.items()},
        "errors": len(errors),
        "first_error": errors[0] if errors else None,
        # Of the machine that runs this script; with --url the server may be elsewhere.
        "cpu": cpu_model(),
        "loadavg_before": [round(x, 2) for x in before],
        "loadavg": [round(x, 2) for x in after],
    }


def report(result):
    ms = result["latency_ms"]
    if "score" in result:
        score = result["score"]
        print(f"hindsight: score {score['all']:.3f} (en {score['en']:.3f}, ru {score['ru']:.3f})")
        print(f"latency per query: p50 {ms['p50']} ms, p95 {ms['p95']} ms")
        print(f"questions with fewer than 5 records: {result['questions_with_fewer_than_5']}")
        return
    print(result["measured"])
    print(f"{result['records']} records, {result['queries']} queries, concurrency 4")
    p50, p95 = ("over the bound" if ms[p] is None else f"{ms[p]} ms" for p in ("p50", "p95"))
    print(f"latency per query: p50 {p50}, p95 {p95}, errors {result['errors']}")
    if result["first_error"]:
        print(f"first error: {result['first_error']}")
    print(f"CPU: {result['cpu']}; load average {result['loadavg_before']} -> {result['loadavg']}")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("command", choices=("quality", "latency"))
    parser.add_argument("--url", help="a running server instead of an own container")
    parser.add_argument("--embeddings", help="local embeddings model of the own container")
    parser.add_argument("--reranker", help="local reranker model of the own container")
    parser.add_argument("--total", type=int, default=10000, help="latency: records in the bank")
    parser.add_argument("--queries", type=int, default=500, help="latency: number of queries")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args(argv)
    if args.url and args.embeddings:
        parser.error("--embeddings configures the own container, not the server at --url")
    if args.url and args.reranker:
        parser.error("--reranker configures the own container, not the server at --url")
    records, questions = load()
    problems = check(records, questions)
    if problems:
        raise SystemExit("\n".join(problems))
    if args.total < len(records) or args.queries < 1:
        parser.error(f"--total is at least {len(records)} and --queries at least 1")
    # A terminated run must still remove its container.
    previous = signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    try:
        with server(args.url, args.embeddings, args.reranker) as url:
            if args.command == "quality":
                result = quality(url, records, questions)
            else:
                result = latency(url, records, questions, args.total, args.queries)
    except Failed as error:
        raise SystemExit(str(error)) from error
    finally:
        signal.signal(signal.SIGTERM, previous)
    embeddings = args.embeddings or "BAAI/bge-small-en-v1.5 (Hindsight default)"
    result["embeddings"] = "as the server at --url was started" if args.url else embeddings
    reranker = args.reranker or "hindsight-ai/hs-rerank-1 (Hindsight default)"
    result["reranker"] = "as the server at --url was started" if args.url else reranker
    if args.json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        print(f"embeddings: {result['embeddings']}")
        print(f"reranker: {result['reranker']}")
        report(result)
    return 0


if __name__ == "__main__":
    sys.exit(main())
