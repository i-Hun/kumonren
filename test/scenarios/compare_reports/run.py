#!/usr/bin/env python3
"""The product scenario of CI: one comparison of the frozen pair, end to end.

A stand-in provider answers with what expected.py computed. The first turn gets a
right answer, the second one an answer with a citation that is not in the report.
"""

import hashlib
import json
import time

import expected
from stack import Stack

MODEL = "synthetic-model"
INPUT_PRICE, OUTPUT_PRICE = 3, 7  # microdollars per token, so a cost is exact
USAGES = [(100, 20), (200, 30)]  # input and output tokens of the two replies
REPLY_DELAY_MS = 5000
SETTINGS = {
    "KUMONREN_MODEL": MODEL,
    "KUMONREN_MODEL_PROFILE": "guided",
    "KUMONREN_MODEL_URL": "http://provider:8080/v1",
    "KUMONREN_MODEL_TIMEOUT_SECONDS": "20",
    "KUMONREN_CLAIM_SECONDS": "30",
    "KUMONREN_PRICE_VERSION": "synthetic-1",
    "KUMONREN_INPUT_PRICE": str(INPUT_PRICE * 1000000),
    "KUMONREN_OUTPUT_PRICE": str(OUTPUT_PRICE * 1000000),
    "KUMONREN_MAX_OUTPUT_TOKENS": "1000",
    "KUMONREN_BUDGET_MICRO": "1000000",
    "KUMONREN_TURN_LIMIT_MICRO": "200000",
    "KUMONREN_TURN_REQUEST_LIMIT": "4",
    "KUMONREN_CONTEXT_TOKENS": "32000",
}


def check(holds, message):
    if not holds:
        raise AssertionError(message)


def same(found, wanted, what):
    check(found == wanted, f"{what}: found {found}, expected {wanted}")


def provider_replies(deltas, aggregate, delay_ms):
    """Reads both reports first, then gives the answer."""
    reads = [
        {
            "id": f"read-{name}",
            "type": "function",
            "function": {"name": "atlas_read", "arguments": json.dumps({"report": name})},
        }
        for name in expected.NAMES
    ]
    answer = {"deltas": deltas, "aggregates": [aggregate], "draft": "Synthetic draft."}
    after_reads = {"bodyPatterns": [{"matchesJsonPath": "$.messages[?(@.role == 'tool')]"}]}
    return [
        reply(2, {}, {"content": "", "tool_calls": reads}, USAGES[0], delay_ms),
        reply(1, after_reads, {"content": json.dumps(answer)}, USAGES[1], delay_ms),
    ]


def reply(priority, condition, message, usage, delay_ms):
    return {
        "priority": priority,
        "request": {"method": "POST", "urlPath": "/v1/chat/completions", **condition},
        "response": {
            "status": 200,
            "fixedDelayMilliseconds": delay_ms,
            "headers": {"content-type": "application/json"},
            "jsonBody": {
                "model": MODEL,
                "choices": [{"message": {"role": "assistant", **message}}],
                "usage": {"prompt_tokens": usage[0], "completion_tokens": usage[1]},
            },
        },
    }


def no_transaction_in_flight(stack, session, number):
    """While the provider works on a request, the database has nothing open."""
    deadline = time.monotonic() + 30
    while len(stack.provider_requests()) < number:
        check(time.monotonic() < deadline, f"the provider got no model request {number}")
        time.sleep(0.1)
    time.sleep(2.5)
    old = stack.rows("""
        select pid, state, query from pg_stat_activity
        where datname = current_database() and pid <> pg_backend_pid()
          and xact_start < clock_timestamp() - interval '1 second'""")
    # Otherwise the look above came too late and proves nothing.
    same(len(stack.provider_requests()), number, "model requests during the look")
    turn = stack.session(session)["messages"][0]["turn"]
    same(turn["state"], "running", f"the turn during model request {number}")
    same(old, [], f"transactions open during model request {number}")


def right_answer(stack, reports):
    session = "right-answer"
    deltas, aggregate = expected.compare(reports), expected.total_sessions(reports)
    stack.script_provider(provider_replies(deltas, aggregate, REPLY_DELAY_MS))
    same(stack.send(session), {"sequence": 1, "replayed": False}, "the first request")
    for number in (1, 2):
        no_transaction_in_flight(stack, session, number)
    turn = stack.ended(session, 30)["messages"][0]["turn"]
    same(turn["state"], "done", f"the turn {turn}")
    print("ok: no transaction was open during a model request")

    check_answer(json.loads(turn["answer"]), reports, deltas, aggregate)
    print("ok: every delta, the aggregate and every citation are right")

    same(stack.send(session), {"sequence": 1, "replayed": True}, "the repeated request")
    same(len(stack.session(session)["messages"]), 1, "messages after the repeat")
    stored = stack.rows("select turn_id, body from sessions.answer")
    same(stored, [{"turn_id": turn["turn_id"], "body": turn["answer"]}], "stored answers")
    print("ok: a repeated request changed nothing")

    documents = stack.rows("select name, sha256 from mcp_hub.document order by name")
    files = expected.report_files()
    digests = [
        {"name": name, "sha256": hashlib.sha256(text.encode("utf-8")).hexdigest()}
        for name, text in sorted(files.items())
    ]
    same(documents, digests, "stored documents")

    check_money(stack, session, turn["turn_id"])
    print("ok: both model requests are charged at their exact cost")

    check_white_list(stack.provider_requests())
    print("ok: the model saw only white-listed fields")


def check_answer(answer, reports, deltas, aggregate):
    wanted = []
    for delta in deltas:
        public = {key: value for key, value in delta.items() if not key.startswith("path_")}
        public["citations"] = [
            {"report": report, "pointer": pointer, "value": value}
            for report, pointer, value in expected.citations(delta)
        ]
        wanted.append(public)
    same(answer, {"deltas": wanted, "aggregates": [aggregate]}, "the answer")
    for delta in answer["deltas"]:
        for citation in delta["citations"]:
            found = expected.resolve(reports[citation["report"]], citation["pointer"])
            same(found, citation["value"], f"the value under {citation['pointer']}")


def check_money(stack, session, turn_id):
    same(len(stack.provider_requests()), len(USAGES), "model requests")
    charges = stack.rows("""
        select input_tokens, output_tokens, cost_micro from usage.charge
        order by created_at""")
    costs = [tokens[0] * INPUT_PRICE + tokens[1] * OUTPUT_PRICE for tokens in USAGES]
    wanted = [
        {"input_tokens": tokens[0], "output_tokens": tokens[1], "cost_micro": cost}
        for tokens, cost in zip(USAGES, costs)
    ]
    same(charges, wanted, "charges")
    reservations = stack.rows("select turn_id, state from usage.reservation")
    same(reservations, [{"turn_id": turn_id, "state": "settled"}] * 2, "reservations")
    total = {"settled_micro": sum(costs), "held_micro": 0}
    found = stack.session(session)
    same(found["cost"], total, "the cost of the session")
    same(found["messages"][0]["turn"]["cost"], total, "the cost of the turn")
    budgets = stack.rows("select reserved_micro, settled_micro from usage.budget")
    same(budgets, [{"reserved_micro": 0, "settled_micro": sum(costs)}], "budgets")


def check_white_list(requests):
    """Turns red when the hub stops projecting a report on the white list."""
    contents = [
        message["content"]
        for request in requests
        for message in json.loads(request)["messages"]
        if message["role"] == "tool"
    ]
    same(len(contents), len(expected.NAMES), "reports in the model requests")
    for content in contents:
        paths = {path for path, _, _ in expected.fields(json.loads(content))}
        same(paths - expected.WHITE_LIST, set(), "fields outside the white list")


def wrong_citation(stack, reports):
    """Turns red when the hub stops checking citations."""
    session = "wrong-citation"
    deltas = expected.miscited(expected.compare(reports))
    stack.script_provider(provider_replies(deltas, expected.total_sessions(reports), 0))
    stack.send(session)
    turn = stack.ended(session, 30)["messages"][0]["turn"]
    same((turn["state"], turn.get("code")), ("failed", "answer_refused"), "the second turn")
    answers = stack.rows(
        "select turn_id from sessions.answer where turn_id = :'turn'", turn=turn["turn_id"]
    )
    same(answers, [], "answers of the second turn")
    print("ok: an answer with a wrong citation was refused")


def no_leak(stack, reports):
    """No forbidden text in anything that the hub gave away, stored or logged."""
    logs = {service: stack.logs(service) for service in ("hub", "engine")}
    for service, text in logs.items():
        check(text.strip(), f"{service} has no logs, so the search proves nothing")
    places = {
        "model requests": stack.provider_requests(),
        "session replies": [stack.session("right-answer"), stack.session("wrong-citation")],
        "answers": stack.rows("select body, private_draft from sessions.answer"),
        "audit": stack.rows("select kind, facts from audit.event"),
        "history": stack.rows("select kind, body from history.event"),
        "logs": stack.logs(),
    }
    for place, content in places.items():
        check(content, f"{place}: nothing to search")
        # A model request and an answer are JSON text inside this JSON text.
        text = json.dumps(content, ensure_ascii=False)
        found = [needle for needle in expected.forbidden_needles(reports) if needle in text]
        same(found, [], f"forbidden texts in {place}")
    print("ok: no forbidden text left the hub")


def main():
    reports = expected.load_reports()
    with Stack(SETTINGS) as stack:
        right_answer(stack, reports)
        wrong_citation(stack, reports)
        no_leak(stack, reports)
    print("compare_reports: ok")


if __name__ == "__main__":
    main()
