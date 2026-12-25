#!/usr/bin/env python3
"""Runs the comparison on a real model and records each trial for the judge.

It is not a part of CI: it needs BYTEPLUS_API_KEY and costs money.
scripts/i1_judge.py scores the records.
"""

import argparse
import json
import os
import sys
import time
from pathlib import Path

from stack import Stack

PRICE = {"input": 500000, "output": 2000000}  # microdollars per million tokens
TURN_SECONDS = 300
SETTINGS = {
    "KUMONREN_MODEL": "deepseek-v4-1-flash-economy-261214",
    "KUMONREN_MODEL_PROFILE": "guided",
    "KUMONREN_MODEL_URL": "https://ark.ap-southeast.bytepluses.com/api/v3",
    "KUMONREN_MODEL_TIMEOUT_SECONDS": "120",
    "KUMONREN_CLAIM_SECONDS": "30",
    "KUMONREN_PRICE_VERSION": "byteplus-list",
    "KUMONREN_INPUT_PRICE": str(PRICE["input"]),
    "KUMONREN_OUTPUT_PRICE": str(PRICE["output"]),
    "KUMONREN_MAX_OUTPUT_TOKENS": "4000",
    "KUMONREN_BUDGET_MICRO": "10000000",
    "KUMONREN_TURN_LIMIT_MICRO": "200000",
    "KUMONREN_TURN_REQUEST_LIMIT": "4",
    "KUMONREN_CONTEXT_TOKENS": "32000",
}


def run_trial(stack, trial_id):
    # A fresh agent: the engine keeps nothing, and this one has not run yet.
    stack.compose("up", "--detach", "--no-deps", "--force-recreate", "engine")
    started = time.monotonic()
    stack.send(trial_id)
    session = stack.ended(trial_id, TURN_SECONDS)
    duration_ms = round((time.monotonic() - started) * 1000)
    turn = session["messages"][0]["turn"]
    if turn["state"] == "running":
        # Otherwise the engine of the next trial would go on with this turn.
        stack.stop(trial_id, turn["turn_id"])
        session = stack.ended(trial_id, TURN_SECONDS)
        turn = session["messages"][0]["turn"]
    return {
        "trial_id": trial_id,
        "state": turn["state"],
        "code": turn.get("code"),
        "duration_ms": duration_ms,
        "endpoint": stack.compose("exec", "-T", "hub", "printenv", "KUMONREN_MODEL_URL").strip(),
        **turn_records(stack, turn["turn_id"]),
        "price": PRICE,
        "cost": session["cost"],
        "provider_stand_in_requests": len(stack.provider_requests()),
    }


def turn_records(stack, turn_id):
    reads = stack.rows(
        """select document_name from mcp_hub.document_read
           where turn_id = :'turn' order by created_at""",
        turn=turn_id,
    )
    return {
        "answers": stack.rows(
            "select body, private_draft from sessions.answer where turn_id = :'turn'",
            turn=turn_id,
        ),
        "audit": stack.rows(
            "select kind, facts from audit.event where turn_id = :'turn' order by sequence",
            turn=turn_id,
        ),
        "reads": [row["document_name"] for row in reads],
        "reservations": stack.rows(
            """select request_id, route, price_version, state, maximum_micro
               from usage.reservation where turn_id = :'turn' order by created_at""",
            turn=turn_id,
        ),
        "charges": stack.rows(
            """select c.request_id, c.model_actual, c.input_tokens, c.output_tokens, c.cost_micro
               from usage.charge c join usage.reservation r using (request_id)
               where r.turn_id = :'turn' order by c.created_at""",
            turn=turn_id,
        ),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--trials", type=int, required=True)
    parser.add_argument("--out", type=Path, required=True, help="a new or empty directory")
    arguments = parser.parse_args()
    key = os.environ.get("BYTEPLUS_API_KEY")
    if not key:
        sys.exit("BYTEPLUS_API_KEY is not set")
    arguments.out.mkdir(parents=True, exist_ok=True)
    if any(arguments.out.iterdir()):
        sys.exit(f"{arguments.out} is not empty: old records would be scored too")
    with Stack(SETTINGS | {"KUMONREN_MODEL_KEY": key}) as stack:
        for number in range(1, arguments.trials + 1):
            trial = run_trial(stack, f"t-{number:02}")
            text = json.dumps(trial, ensure_ascii=False, indent=2) + "\n"
            (arguments.out / f"{trial['trial_id']}.json").write_text(text, encoding="utf-8")
            print(f"{trial['trial_id']}: {trial['state']} {trial['code'] or ''}".strip())


if __name__ == "__main__":
    main()
