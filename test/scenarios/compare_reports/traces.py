"""Inspect synthetic post-turn traces in a temporary loopback Jaeger.

From the repository root on a disposable local Docker Compose host, with
loopback ports 4310, 4311 and 16686 free:
    python3 -B test/scenarios/compare_reports/traces.py --inspect

The probe uses frozen reports, WireMock, a random Compose project and an empty
env file. It ignores the installation's .env, Compose overrides, integration
credentials and model settings. No paid model or external collector is needed.
Builds and pulls may need network access. Normal run.py does not start Jaeger.

What to expect
    The first turn finishes while Jaeger is paused. After the export timeout,
    the probe restarts the in-memory receiver and checks the retry by trace ID:
    two model answers, two atlas.read calls and the settled total.

    The second turn times out at the model, three sends in all. Allow about six
    minutes for the exporter to stop waiting for a price. model_no_answer on the
    turn and unknown on the model spans indicate holds, not known charges. The root
    sums settled charges only; zero settled does not mean free. Both traces
    are checked for text fields, canaries and private report values.

    Open the printed http://127.0.0.1:16686/trace/<id> links locally. The probe
    reads /api/traces/<id> without dumping responses or container logs. Press
    Enter to remove the project and traces; omit --inspect for automatic cleanup.
    Only Jaeger's query UI/API is published, not OTLP. Do not expose the UI or
    use production traffic. This is not a secure store, live view or guarantee
    of delivery. A missing trace does not prove that no turn ran.

Correlate locally
    The hub exports one trace after each turn. Its ID is the first 16 bytes of
    SHA-256 of the UTF-8 turn ID, in lowercase hex. Use the root's kumonren.turn.id,
    not a session name. The conversation tag is a digest. Restrict access to IDs
    and timings too.

    This probe does not exercise delegation. Executor turns have separate traces,
    not child spans of the lead. With authorized read-only access to the matching
    local database, bind the lead turn ID as the psql variable lead. Find each
    part's first claim and opening turn, keeping task IDs pseudonymous:

    select p.position, left(encode(sha256(convert_to(p.task_id, 'UTF8')), 'hex'), 32) as task_ref,
           a.claim_no, left(encode(sha256(convert_to(t.turn_id, 'UTF8')), 'hex'), 32) as trace_id
    from delegation.part p
    join tasks.claim a on a.task_id = p.task_id and a.claim_no = 1
    join lateral (select turn_id, finished_at from sessions.turn
                  where session_id = p.session_id order by message_sequence limit 1) t on true
    where p.lead_turn_id = :'lead' and t.finished_at is not null
    order by p.position;

    Later claims use different sessions. For recorded goal cycles, look up
    tasks.cycle by (task_id, claim_no, cycle_no) and hash its non-null turn_id
    as above. OTLP has no task or claim tags. Some turns have no task or retained
    records. Never infer delegation from timing alone.

    For a regression, create synthetic inputs and an independent check.
    Do not include raw traces, logs, prompts or replies.
"""

import argparse
import hashlib
import http.client
import json
import secrets
import time
import urllib.error

from run import SETTINGS, check, expected, provider_replies
from stack import HTTP, Stack

UI = "http://127.0.0.1:16686"
TEXT_FIELDS = ("gen_ai.input.messages", "gen_ai.output.messages", "gen_ai.tool.call.arguments",
               "gen_ai.tool.call.result", "Synthetic draft")


def digest(value):
    return hashlib.sha256(value.encode()).hexdigest()[:32]


def wait_for(read, seconds, what, interval=1):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        result = read()
        if result:
            return result
        time.sleep(interval)
    raise AssertionError(f"timed out waiting for {what}")


def lookup(trace_id):
    try:
        with HTTP.open(f"{UI}/api/traces/{trace_id}", timeout=4) as response:
            return json.load(response)["data"]
    except urllib.error.HTTPError as error:
        with error:
            if error.code != 404:
                raise
        return None


def verify(turn, session, marker, forbidden=()):
    trace_id = digest(turn["turn_id"])
    failed = turn["state"] == "failed"
    # Unknown prices wait five minutes, plus the next export lease and poll.
    traces = wait_for(lambda: lookup(trace_id), 390 if failed else 30, "Jaeger trace", interval=5)
    body = json.dumps(traces, ensure_ascii=False)
    for needle in (marker, session, *TEXT_FIELDS, *forbidden):
        check(needle not in body, "private text or text attribute reached Jaeger")
    [trace] = traces
    spans = trace["spans"]
    check(trace["traceID"] == trace_id, "wrong trace")
    check(len({s["spanID"] for s in spans}) == len(spans), "duplicate span IDs")
    [root] = [s for s in spans if s["operationName"] == "invoke_agent"]
    total = models = tools = 0
    for span in spans:
        tags = {t["key"]: t["value"] for t in span["tags"]}
        check(span["traceID"] == trace_id, "wrong span trace ID")
        check(span["startTime"] > 0 and span["duration"] >= 0, "invalid span time")
        outcome = tags["kumonren.outcome"]
        if span is root:
            check(outcome == turn["state"] and not span["references"], "wrong turn outcome or parent")
            check(tags["kumonren.turn.id"] == turn["turn_id"], "wrong turn ID")
            check(tags["gen_ai.conversation.id"] == digest(session), "wrong session digest")
            check(tags["kumonren.turn.cost_micro"] == turn["cost"]["settled_micro"], "wrong settled total")
            if failed:
                check(tags.get("error.type") == turn["code"] == "model_no_answer", "wrong turn failure")
            continue
        [parent] = span["references"]
        check(parent["refType"] == "CHILD_OF" and parent["spanID"] == root["spanID"]
              and parent["traceID"] == trace_id, "wrong span parent")
        if tags["gen_ai.operation.name"] == "chat":
            models += 1
            check(tags["gen_ai.request.model"] == SETTINGS["KUMONREN_MODEL"], "wrong model route")
            if failed:
                check(outcome == "unknown", "expected unknown model outcome")
                check(not tags.keys() & {"kumonren.cost_micro", "gen_ai.usage.input_tokens",
                                         "gen_ai.usage.output_tokens", "gen_ai.response.model"},
                      "unknown request has a price or reply")
            else:
                check(outcome == "answered" and tags["gen_ai.response.model"] == SETTINGS["KUMONREN_MODEL"],
                      "wrong model answer")
                total += tags["kumonren.cost_micro"]
        else:
            tools += 1
            check(tags["gen_ai.operation.name"] == "execute_tool" and tags["gen_ai.tool.name"] == "atlas.read"
                  and outcome == "returned", "wrong tool or outcome")
    check(total == turn["cost"]["settled_micro"], "model charges do not match the turn")
    if failed:
        check((models, tools) == (3, 0) and turn["cost"]["held_micro"] > 0, "expected three held model requests")
        price = "price unknown (held)"
    else:
        check((models, tools) == (2, 2) and turn["cost"]["held_micro"] == 0, "expected two answers and two reads")
        price = f"{total} microdollars"
    print(f"{UI}/trace/{trace_id}  {turn['state']}, {root['duration']} us, {price}, no text", flush=True)


def exercise(stack):
    reports = expected.load_reports()
    deltas, aggregate = expected.compare(reports), expected.total_sessions(reports)
    session, slow = secrets.token_hex(16), secrets.token_hex(16)
    marker = secrets.token_hex(24)
    forbidden = expected.forbidden_needles(reports) | {session, slow}
    stack.script_provider(provider_replies(deltas, aggregate, 0))
    stack.compose("pause", "jaeger")
    try:
        stack.send(session, marker)
        turn = stack.ended(session, 30)["messages"][0]["turn"]
        check(turn["state"] == "done", "turn did not finish with paused receiver")
        wait_for(lambda: "traces not sent: the receiver does not answer" in stack.logs("hub"),
                 30, "export timeout")
    finally:
        stack.compose("unpause", "jaeger")
    # Clear Jaeger's memory so a buffered POST cannot stand in for a retry.
    stack.compose("restart", "jaeger")
    stack.script_provider(provider_replies(deltas, aggregate, 10000))
    stack.send(slow, marker)
    failed = stack.ended(slow, 30)["messages"][0]["turn"]
    check(failed["state"] == "failed" and failed.get("code") == "model_no_answer", "expected provider timeout")
    check(failed["cost"]["held_micro"] > 0, "unknown price was lost")
    wait_for(lambda: stack.rows("select exported from audit.turn_export where turn_id = :'id' and exported",
                                id=turn["turn_id"]), 85, "export retry", interval=5)
    verify(turn, session, marker, forbidden)
    verify(failed, slow, marker, forbidden)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--inspect", action="store_true", help="keep the UI open until Enter")
    args = parser.parse_args()
    try:
        with Stack(SETTINGS | {"KUMONREN_MODEL_TIMEOUT_SECONDS": "4"}, traces=True) as stack:
            exercise(stack)
            if args.inspect:
                input("Enter to remove the synthetic stack and its traces: ")
    except AssertionError as error:
        # Only fixed check descriptions, never the actual values from a span.
        raise SystemExit(f"trace check failed: {error}") from None
    except (RuntimeError, OSError, http.client.HTTPException, ValueError, LookupError, TypeError, EOFError) as error:
        # HTTP errors from the shared scenario can include a raw response body.
        raise SystemExit(f"trace probe failed: {type(error).__name__}") from None


if __name__ == "__main__":
    main()
