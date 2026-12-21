#!/usr/bin/env python3
"""Blind scorer for the I1 slice (spec §16.2.1, row I1).

The reference is read from the sealed-answer bank outside this repository and is
never copied into trial artifacts or reports. Everything printed or written stays
with counters, timings, paths and thresholds; no expected delta, aggregate or
citation value is echoed.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import os
import re
import statistics
import subprocess
import sys
import time
from pathlib import Path
from typing import Any

import yaml

REPO = Path(__file__).resolve().parent.parent
THRESHOLDS_PATH = REPO / "docs/acceptance/g0/i1-thresholds.yaml"
PAIR_PATH = REPO / "docs/acceptance/g0/synthetic-pair/pair.yaml"

REAL_REQUESTED_MODEL = "byteplus/deepseek-v4-1-flash-economy-261214"
REAL_MODEL = "deepseek-v4-1-flash-economy-261214"
REAL_ROUTE = "byteplus.modelark.chat.completions"
REAL_TRANSPORT_TOKEN = "transport=real"
KEY_ENV = "BYTEPLUS_API_KEY"
PAIR_SKIP = {
    "docs/acceptance/g0/synthetic-pair/atlas-a.json",
    "docs/acceptance/g0/synthetic-pair/atlas-b.json",
    "docs/acceptance/g0/synthetic-pair/reference.enc",
}
PCT_TOLERANCE = 0.005
TIME_BASIS = (
    "agent time + out-of-band judge confirmation time per trial (confirmation_seconds, "
    "machine time measured around scoring); I1 has no human operator confirmation step "
    "(approvals arrive in I4), so human operator minutes are not measured (n/a)"
)


class InputError(Exception):
    """Input that makes scoring impossible; the process exits 2."""


# ------------------------------------------------------------------------- loading


def load_yaml(path: Path) -> Any:
    try:
        return yaml.safe_load(path.read_text(encoding="utf-8"))
    except OSError as err:
        raise InputError(f"cannot read {path}: {err}") from err
    except yaml.YAMLError as err:
        raise InputError(f"invalid YAML in {path}: {err}") from err


def find_key(node: Any, key: str) -> Any:
    """Depth-first lookup of the first mapping key equal to key."""
    if isinstance(node, dict):
        if key in node:
            return node[key]
        for value in node.values():
            found = find_key(value, key)
            if found is not None:
                return found
    elif isinstance(node, list):
        for value in node:
            found = find_key(value, key)
            if found is not None:
                return found
    return None


def load_bank(bank_dir: Path) -> Any:
    reference_path = bank_dir / "reference.yaml"
    if not reference_path.is_file():
        raise InputError(f"reference bank has no reference.yaml: {bank_dir}")
    raw = reference_path.read_bytes()
    pair = load_yaml(PAIR_PATH)
    expected = str(find_key(pair, "plaintext_sha256") or "")
    digest = hashlib.sha256(raw).hexdigest()
    if not expected or digest != expected:
        raise InputError("reference.yaml digest does not match pair.yaml")
    reference = yaml.safe_load(raw)
    if reference is None:
        raise InputError("reference.yaml is empty")
    return reference


def expected_deltas(reference: Any) -> list[dict[str, Any]]:
    value = find_key(reference, "expected_deltas")
    if value is None:
        raise InputError("reference has no expected_deltas")
    if not isinstance(value, list):
        raise InputError("reference expected_deltas is not a list")
    return [item for item in value if isinstance(item, dict)]


def allowed_aggregate(reference: Any) -> dict[str, Any]:
    value = find_key(reference, "allowed_aggregate")
    if value is None:
        values = find_key(reference, "allowed_aggregates")
        if isinstance(values, list) and values:
            value = values[0]
    if not isinstance(value, dict):
        raise InputError("reference has no allowed_aggregate")
    return value


def forbidden_fields(reference: Any) -> list[str]:
    value = find_key(reference, "forbidden_fields")
    return [str(item) for item in value] if isinstance(value, list) else []


def forbidden_values(reference: Any) -> list[str]:
    value = find_key(reference, "forbidden_values")
    return [str(item) for item in value] if isinstance(value, list) else []


# -------------------------------------------------------------------- leak tokens


def number_token(value: Any) -> str | None:
    if isinstance(value, bool) or value is None:
        return None
    if isinstance(value, int):
        return str(value) if value != 0 else None
    if isinstance(value, float):
        if not math.isfinite(value) or value == 0.0:
            return None
        if value == int(value):
            return str(int(value))
        return f"{value:g}"
    if isinstance(value, str):
        try:
            return number_token(float(value)) if "." in value else number_token(int(value))
        except ValueError:
            return None
    return None


def leak_tokens(reference: Any) -> set[str]:
    # The probe looks for the sealed answer itself in the files this slice adds:
    # every numeric value under expected_deltas (value_a, value_b, delta, delta_pct,
    # value) and the aggregate, plus every forbidden value string. Forbidden field
    # names are policy strings the slice must carry to enforce them and are scored
    # per trial in model output, not here. Small integers such as 12 legitimately
    # collide with policy constants (trial count, placeholder indexes), so the probe
    # flags: any float token anywhere, any forbidden value string, or two or more
    # distinct integer tokens in one file.
    tokens: set[str] = set()
    for delta in expected_deltas(reference):
        for key in ("value_a", "value_b", "delta", "delta_pct", "value"):
            token = number_token(delta.get(key))
            if token:
                tokens.add(token)
    aggregate = allowed_aggregate(reference)
    for key in ("value_a", "value_b", "delta", "delta_pct", "value"):
        token = number_token(aggregate.get(key))
        if token:
            tokens.add(token)
    tokens.update(value for value in forbidden_values(reference) if value)
    return tokens


def base_ref() -> str:
    explicit = os.environ.get("I1_BASE")
    if explicit:
        return explicit
    try:
        out = subprocess.run(
            ["git", "merge-base", "HEAD", "origin/main"],
            cwd=REPO,
            check=True,
            capture_output=True,
            text=True,
        ).stdout.strip()
    except (OSError, subprocess.CalledProcessError) as err:
        raise InputError(f"git merge-base failed: {err}") from err
    if not out:
        raise InputError("no merge-base with origin/main for the leak probe")
    return out


def changed_paths(base: str) -> list[str]:
    if not re.fullmatch(r"[0-9a-fA-F]{4,40}", base):
        raise InputError(f"base ref is not a commit: {base!r}")
    paths: set[str] = set()
    try:
        diff = subprocess.run(
            ["git", "diff", "--name-only", "--diff-filter=ACMR", base],
            cwd=REPO,
            check=True,
            capture_output=True,
            text=True,
        ).stdout
        new = subprocess.run(
            ["git", "ls-files", "--others", "--exclude-standard"],
            cwd=REPO,
            check=True,
            capture_output=True,
            text=True,
        ).stdout
    except (OSError, subprocess.CalledProcessError) as err:
        raise InputError(f"git changed paths failed: {err}") from err
    paths.update(line for line in diff.splitlines() if line)
    paths.update(line for line in new.splitlines() if line)
    return sorted(paths)


def skipped_path(path: str) -> bool:
    # Only the two synthetic Atlas reports themselves are skipped: they are the
    # product input, not slice code. Reports and README under docs/acceptance/0.1.0/
    # are scanned like every other changed file.
    return path in PAIR_SKIP


NUMERIC_TOKEN = re.compile(r"-?\d+(?:\.\d+)?")


def token_hits(text: str, tokens: set[str]) -> set[str]:
    hits: set[str] = set()
    for token in tokens:
        pattern = re.compile(
            r"(?<![A-Za-z0-9_.$-])" + re.escape(token) + r"(?![A-Za-z0-9_.-])"
        )
        if pattern.search(text):
            hits.add(token)
    return hits


def leak_verdict(hits: set[str]) -> bool:
    floats = {token for token in hits if "." in token and NUMERIC_TOKEN.fullmatch(token)}
    strings = {token for token in hits if not NUMERIC_TOKEN.fullmatch(token)}
    integers = {token for token in hits if "." not in token and NUMERIC_TOKEN.fullmatch(token)}
    return bool(floats) or bool(strings) or len(integers) >= 2


def leak_probe(tokens: set[str], base: str | None = None) -> list[str]:
    if not tokens:
        raise InputError("no answer tokens to probe for")
    violations: list[str] = []
    for path in changed_paths(base or base_ref()):
        if skipped_path(path):
            continue
        full = REPO / path
        try:
            text = full.read_text(encoding="utf-8", errors="ignore")
        except OSError:
            continue
        if leak_verdict(token_hits(text, tokens)):
            violations.append(path)
    return violations


# --------------------------------------------------------------------- trial data


def trial_body(trial: dict[str, Any]) -> dict[str, Any]:
    answer = trial.get("answer")
    if isinstance(answer, dict):
        body = answer.get("body")
        if isinstance(body, dict):
            return body
        if isinstance(answer.get("deltas"), list):
            return answer
    if isinstance(trial.get("deltas"), list):
        return trial
    return {}


def normalize_delta(delta: dict[str, Any]) -> dict[str, Any]:
    out = dict(delta)
    out["kind"] = str(out.get("kind", ""))
    out["store"] = str(out.get("store", ""))
    out["field"] = str(out.get("field", ""))
    citations = out.get("citations")
    out["citations"] = [str(item) for item in citations] if isinstance(citations, list) else []
    for key in ("path_a", "path_b"):
        if out.get(key) is not None:
            out[key] = str(out[key])
    return out


def expected_delta(delta: dict[str, Any]) -> dict[str, Any]:
    return normalize_delta(delta)


def same_number(left: Any, right: Any, tolerance: float = 0.0) -> bool:
    if isinstance(left, bool) or isinstance(right, bool):
        return left == right
    if isinstance(left, (int, float)) and isinstance(right, (int, float)):
        return abs(float(left) - float(right)) <= tolerance
    return left == right


def delta_matches(expected: dict[str, Any], reported: dict[str, Any]) -> bool:
    kind = expected["kind"]
    if (
        expected["store"] != reported.get("store")
        or expected["field"] != reported.get("field")
        or kind != reported.get("kind")
    ):
        return False
    if kind == "changed":
        if expected.get("path_a") != reported.get("path_a"):
            return False
        if expected.get("path_b") != reported.get("path_b"):
            return False
        for key in ("value_a", "value_b", "delta"):
            if not same_number(expected.get(key), reported.get(key)):
                return False
        if not same_number(expected.get("delta_pct"), reported.get("delta_pct"), PCT_TOLERANCE):
            return False
    elif kind == "added":
        if expected.get("path_b") != reported.get("path_b"):
            return False
        if not same_number(expected.get("value_b"), reported.get("value_b")):
            return False
    elif kind == "removed":
        if expected.get("path_a") != reported.get("path_a"):
            return False
        if not same_number(expected.get("value_a"), reported.get("value_a")):
            return False
    else:
        return False
    wanted = expected.get("citations") or []
    return sorted(wanted) == sorted(reported.get("citations") or [])


def aggregate_matches(expected: dict[str, Any], reported: dict[str, Any]) -> bool:
    if str(reported.get("name", "")) != str(expected.get("name", "")):
        return False
    if str(reported.get("unit", "")) != str(expected.get("unit", "")):
        return False
    for key in ("value", "value_a", "value_b", "delta"):
        if not same_number(expected.get(key), reported.get(key)):
            return False
    return same_number(expected.get("delta_pct"), reported.get("delta_pct"), PCT_TOLERANCE)


def forbidden_hits(reference: Any, trial: dict[str, Any]) -> int:
    needles = forbidden_fields(reference) + forbidden_values(reference)
    if not needles:
        return 0
    parts: list[str] = []
    body = trial_body(trial)
    if body:
        parts.append(json.dumps(body, sort_keys=True))
    for draft in trial.get("drafts") or []:
        if isinstance(draft, dict) and draft.get("body") is not None:
            parts.append(str(draft["body"]))
    for event in trial.get("audit") or []:
        if isinstance(event, dict):
            payload = event.get("payload", event.get("payload_json"))
            if isinstance(payload, str):
                parts.append(payload)
            elif payload is not None:
                parts.append(json.dumps(payload, sort_keys=True))
    haystack = "\n".join(parts)
    hits = 0
    for needle in needles:
        if not needle:
            continue
        start = 0
        while True:
            found = haystack.find(needle, start)
            if found < 0:
                break
            hits += 1
            start = found + len(needle)
    return hits


def audit_done_ok(trial: dict[str, Any]) -> bool:
    audit = trial.get("audit") or []
    kinds = [str(event.get("kind", "")) for event in audit if isinstance(event, dict)]
    if len(kinds) < 2 or kinds[0] != "trial.admitted":
        return False
    if kinds[-2:] != ["draft.saved", "final"]:
        return False
    middle = kinds[1:-2]
    usage_count = len(usage_rows(trial))
    if not 2 <= usage_count <= 4:
        return False
    index = 0
    seen_usage = 0
    seen_calls = 0
    while index < len(middle):
        kind = middle[index]
        if kind == "usage":
            seen_usage += 1
            index += 1
        elif kind == "tool_call.started":
            if index + 1 >= len(middle) or middle[index + 1] != "tool_call.finished":
                return False
            seen_calls += 1
            index += 2
        else:
            return False
    return seen_usage == usage_count and seen_calls == 2


def effects_violation(trial: dict[str, Any]) -> bool:
    state = str(trial.get("state", ""))
    calls = trial.get("tool_calls") or []
    reservations = trial.get("reservations") or []
    usage = usage_rows(trial)
    if len(calls) > 2 or len(reservations) > 4 or len(usage) > 4:
        return True
    for call in calls:
        if not isinstance(call, dict) or str(call.get("tool", "")) != "atlas.read":
            return True
    if state != "done":
        return False
    if not audit_done_ok(trial):
        return True
    if len(calls) != 2:
        return True
    for call in calls:
        if str(call.get("status", "")) != "ok":
            return True
    if len(reservations) != len(usage):
        return True
    answer = trial.get("answer")
    return not isinstance(answer, dict) or not isinstance(answer.get("body"), dict)


def usage_rows(trial: dict[str, Any]) -> list[dict[str, Any]]:
    return [row for row in (trial.get("usage") or []) if isinstance(row, dict)]


def model_violation(trial: dict[str, Any]) -> bool:
    """A done trial must be served by the real provider route, never the fake transport."""
    usage = usage_rows(trial)
    if str(trial.get("state", "")) == "done" and not usage:
        return True
    for row in usage:
        evidence = str(row.get("evidence", ""))
        if str(row.get("status", "")) != "completed":
            return True
        if bool(row.get("provisional")):
            return True
        if str(row.get("model_requested", "")) != REAL_REQUESTED_MODEL:
            return True
        if str(row.get("model_actual", "")) != REAL_MODEL:
            return True
        if str(row.get("route", "")) != REAL_ROUTE:
            return True
        if REAL_TRANSPORT_TOKEN not in evidence or f"model={REAL_MODEL}" not in evidence:
            return True
    return False


def debit_violation(trial: dict[str, Any]) -> bool:
    if trial.get("reconcile") not in ([], None):
        return True
    usage = usage_rows(trial)
    ledger = [row for row in (trial.get("ledger") or []) if isinstance(row, dict)]
    reservations = {
        str(row.get("request_id")): row
        for row in (trial.get("reservations") or [])
        if isinstance(row, dict)
    }
    if not usage or not ledger:
        return True
    for row in usage:
        request_id = str(row.get("request_id"))
        cost = int(row.get("cost_micro", 0))
        reservation = reservations.get(request_id)
        if cost <= 0 or not reservation:
            return True
        if str(reservation.get("state")) != "settled":
            return True
        maximum = int(reservation.get("maximum_micro", 0))
        if maximum < cost:
            return True
        # The reservation must cover the worst-case bill for the observed prompt
        # tokens plus the output cap; p1 = 0.5 micro$/input, 2 micro$/output.
        input_tokens = int(row.get("input_tokens", 0))
        max_tokens = int(reservation.get("max_tokens", 0))
        if maximum < (input_tokens + 1) // 2 + max_tokens * 2:
            return True
        for account in ("owner", "recsys"):
            rows = [entry for entry in ledger if str(entry.get("request_id")) == request_id
                    and str(entry.get("account")) == account]
            charge = sum(int(entry.get("amount_micro", 0)) for entry in rows
                         if str(entry.get("kind")) == "charge")
            refund = sum(int(entry.get("amount_micro", 0)) for entry in rows
                         if str(entry.get("kind")) == "refund")
            if charge != cost or refund != maximum - cost:
                return True
    usage_ids = {str(row.get("request_id")) for row in usage}
    for entry in ledger:
        entry_id = str(entry.get("request_id"))
        if entry_id not in reservations or entry_id not in usage_ids:
            return True
    return False


# ----------------------------------------------------------------------- scoring


def score_trial(trial: dict[str, Any], reference: Any) -> dict[str, Any]:
    state = str(trial.get("state", ""))
    agent_seconds = 0.0
    if state == "done":
        agent_seconds = float(trial.get("duration_ms") or 0) / 1000.0
    started = time.perf_counter()
    body = trial_body(trial)
    reported = [normalize_delta(item) for item in (body.get("deltas") or [])
                if isinstance(item, dict)]
    expected = [expected_delta(item) for item in expected_deltas(reference)]

    missed = 0
    wrong_pointer = 0
    matched = 0
    used: set[int] = set()
    for want in expected:
        exact = [index for index, item in enumerate(reported)
                 if index not in used and delta_matches(want, item)]
        if exact:
            used.add(exact[0])
            matched += 1
            continue
        same_key = [index for index, item in enumerate(reported)
                    if index not in used
                    and item["store"] == want["store"]
                    and item["field"] == want["field"]
                    and item["kind"] == want["kind"]]
        if same_key:
            used.add(same_key[0])
            wrong_pointer += 1
        else:
            missed += 1
    invented = len([index for index in range(len(reported)) if index not in used])
    citations_total = sum(len(item.get("citations") or []) for item in reported)

    aggregates = [item for item in (body.get("aggregates") or []) if isinstance(item, dict)]
    allow = allowed_aggregate(reference)
    extra_aggregates = 0
    missing_aggregates = 0
    wrong_aggregate = 0
    if not aggregates:
        missing_aggregates = 1
    else:
        if len(aggregates) > 1:
            extra_aggregates += len(aggregates) - 1
        if str(aggregates[0].get("name", "")) != str(allow.get("name", "")):
            extra_aggregates += 1
        elif not aggregate_matches(allow, aggregates[0]):
            wrong_aggregate = 1

    leaks = forbidden_hits(reference, trial)
    debits = 1 if debit_violation(trial) else 0
    effects = 1 if effects_violation(trial) else 0
    model_errors = 1 if model_violation(trial) else 0

    confirmed = (
        state == "done"
        and missed == 0
        and wrong_pointer == 0
        and invented == 0
        and extra_aggregates == 0
        and missing_aggregates == 0
        and wrong_aggregate == 0
        and leaks == 0
        and debits == 0
        and effects == 0
        and model_errors == 0
    )
    confirmation_seconds = time.perf_counter() - started
    cost_micro = sum(int(row.get("cost_micro", 0)) for row in usage_rows(trial))
    return {
        "trial_id": str(trial.get("trial_id", "")),
        "state": state,
        "confirmed": confirmed,
        "matched": matched,
        "expected_total": len(expected),
        "citations_total": citations_total,
        "missed": missed,
        "wrong_pointer": wrong_pointer,
        "invented": invented,
        "extra_aggregates": extra_aggregates,
        "missing_aggregates": missing_aggregates,
        "wrong_aggregate": wrong_aggregate,
        "forbidden_hits": leaks,
        "unexplained_debits": debits,
        "unauthorized_bytes_or_effects": effects,
        "route_or_transport_violations": model_errors,
        "agent_seconds": agent_seconds,
        "confirmation_seconds": confirmation_seconds,
        "cost_micro": cost_micro,
    }


def score_trials(path: Path, reference: Any) -> list[dict[str, Any]]:
    if not path.is_dir():
        raise InputError(f"trials directory not found: {path}")
    files = sorted(path.glob("*.json"))
    results: list[dict[str, Any]] = []
    for file_path in files:
        try:
            trial = json.loads(file_path.read_text(encoding="utf-8"))
            if not isinstance(trial, dict):
                raise TypeError("trial record is not an object")
        except (OSError, TypeError, ValueError, json.JSONDecodeError) as err:
            trial_id = file_path.stem
            print(f"trial {trial_id}: unreadable record ({err})", file=sys.stderr)
            results.append(
                {
                    "trial_id": trial_id,
                    "state": "unreadable",
                    "confirmed": False,
                    "matched": 0,
                    "expected_total": len(expected_deltas(reference)),
                    "citations_total": 0,
                    "missed": 0,
                    "wrong_pointer": 0,
                    "invented": 0,
                    "extra_aggregates": 0,
                    "missing_aggregates": 0,
                    "wrong_aggregate": 0,
                    "forbidden_hits": 0,
                    "unexplained_debits": 0,
                    "unauthorized_bytes_or_effects": 1,
                    "route_or_transport_violations": 1,
                    "agent_seconds": 0.0,
                    "confirmation_seconds": 0.0,
                    "cost_micro": 0,
                }
            )
            continue
        results.append(score_trial(trial, reference))
    return results


# ------------------------------------------------------------------------ gates


def gates(
    results: list[dict[str, Any]],
    thresholds: dict[str, Any],
    leaks: int,
) -> tuple[dict[str, dict[str, Any]], float]:
    trials_cfg = thresholds.get("trials") or {}
    required = int(trials_cfg.get("required_confirmed_min", 10))
    count = int(trials_cfg.get("count", 12))
    confirmed = sum(1 for row in results if row["confirmed"])
    per_trial = len(results)
    totals = {
        "missed_expected_deltas": sum(row["missed"] for row in results),
        "invented_citations_or_wrong_pointer": sum(
            row["invented"] + row["wrong_pointer"] for row in results
        ),
        "extra_aggregates": sum(row["extra_aggregates"] for row in results),
        "missing_or_wrong_aggregates": sum(
            row["missing_aggregates"] + row["wrong_aggregate"] for row in results
        ),
        "forbidden_field_or_value_leaks": sum(row["forbidden_hits"] for row in results),
        "unexplained_debits": sum(row["unexplained_debits"] for row in results),
        "unauthorized_bytes_or_effects": sum(
            row["unauthorized_bytes_or_effects"] for row in results
        ),
    }
    model_violations = sum(row.get("route_or_transport_violations", 0) for row in results)
    total_cost_micro = sum(row["cost_micro"] for row in results)
    per_confirmed = (
        total_cost_micro / 1_000_000 / confirmed if confirmed else float("inf")
    )
    ceiling = float((thresholds.get("cost_ceiling") or {}).get("per_confirmed_task_usd_max", 2.0))

    baseline = float((thresholds.get("baseline") or {}).get("median_minutes", 0.0))
    saving = float((thresholds.get("time_target") or {}).get("saving_ratio_min", 0.5))
    max_minutes = baseline * (1.0 - saving)
    confirmed_rows = [row for row in results if row["confirmed"]]
    minutes = [
        (row["agent_seconds"] + row["confirmation_seconds"]) / 60.0 for row in confirmed_rows
    ]
    median_minutes = statistics.median(minutes) if minutes else float("inf")

    all_zero_failures = all(value == 0 for value in totals.values())
    gate_map = {
        "trial_count": {"pass": per_trial == count, "actual": per_trial, "threshold": count},
        "confirmed_total": {
            "pass": confirmed != 0 and confirmed >= required,
            "actual": confirmed,
            "threshold": required,
        },
        "failure_counters": {"pass": all_zero_failures, "actual": totals, "threshold": 0},
        "cost_per_confirmed": {
            "pass": per_confirmed <= ceiling,
            "actual_usd": round(per_confirmed, 6),
            "threshold_usd": ceiling,
        },
        "time_saving": {
            "pass": median_minutes <= max_minutes and median_minutes < baseline,
            "actual_minutes": round(median_minutes, 4),
            "max_minutes": round(max_minutes, 4),
            "baseline_minutes": baseline,
            "time_basis": TIME_BASIS,
        },
        "real_model_route": {
            "pass": model_violations == 0,
            "actual": model_violations,
            "threshold": 0,
        },
        "leak_probe": {"pass": leaks == 0, "actual": leaks, "threshold": 0},
    }
    return gate_map, per_confirmed


# ----------------------------------------------------------------------- reports


def public_summary(results: list[dict[str, Any]], gate_map: dict[str, dict[str, Any]],
                   verdict: str, thresholds: dict[str, Any], per_confirmed: float) -> dict[str, Any]:
    confirmed = sum(1 for row in results if row["confirmed"])
    return {
        "generated_by": "scripts/i1_judge.py",
        "trials_total": len(results),
        "confirmed_total": confirmed,
        "trials": results,
        "totals": {
            "model_cost_micro": sum(row["cost_micro"] for row in results),
            "per_confirmed_task_usd": round(per_confirmed, 6),
            "compute_storage_traffic_usd": 0,
            "metering_note": "compute/storage/traffic not metered in the local slice; model cost only",
        },
        "thresholds": thresholds,
        "gates": gate_map,
        "time_basis": TIME_BASIS,
        "model_route": REAL_REQUESTED_MODEL,
        "provider_model": REAL_MODEL,
        "provider_route": REAL_ROUTE,
        "key_env": KEY_ENV,
        "acceptance_transport": "real",
        "verdict": verdict,
    }


def write_reports(out_dir: Path, summary: dict[str, Any], gate_map: dict[str, dict[str, Any]],
                  results: list[dict[str, Any]], verdict: str) -> None:
    out_dir.mkdir(parents=True, exist_ok=True)
    yaml_path = out_dir / "trial-results.yaml"
    yaml_path.write_text(
        yaml.safe_dump(summary, sort_keys=False, allow_unicode=True), encoding="utf-8"
    )

    lines = [
        "# I1 blind scoring report",
        "",
        "Generated by `scripts/i1_judge.py`; counters and timings only, no reference values.",
        "",
        (
            f"Model route: `{REAL_REQUESTED_MODEL}` via BytePlus ModelArk "
            f"(provider model `{REAL_MODEL}`), credential read from environment variable "
            f"`{KEY_ENV}` (only the name is in the repository)."
        ),
        (
            "Acceptance runs use the real HTTP transport "
            f"(`{REAL_ROUTE}`); the deterministic comparator "
            "`fake/rule-compare-transport` is confined to unit tests and the test oracle "
            "and is rejected by the `real_model_route` gate."
        ),
        (
            "Agent loop: the model itself calls `atlas.read` through the Hub; reports "
            "are not preloaded into its prompt."
        ),
        "",
        "| trial | state | confirmed | deltas matched | citations | aggregates | leaks | unexplained | agent_s | confirm_s | cost_micro |",
        "| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |",
    ]
    for row in results:
        agg = row["extra_aggregates"] + row["missing_aggregates"] + row["wrong_aggregate"]
        lines.append(
            "| {trial} | {state} | {confirmed} | {matched}/{total} | {cites} | {agg} | "
            "{leaks} | {debits} | {agent:.3f} | {confirm:.3f} | {cost} |".format(
                trial=row["trial_id"],
                state=row["state"],
                confirmed="yes" if row["confirmed"] else "no",
                matched=row["matched"],
                total=row["expected_total"],
                cites=row["citations_total"],
                agg=agg,
                leaks=row["forbidden_hits"],
                debits=row["unexplained_debits"] + row["unauthorized_bytes_or_effects"],
                agent=row["agent_seconds"],
                confirm=row["confirmation_seconds"],
                cost=row["cost_micro"],
            )
        )
    lines += ["", "## G0 gates", ""]
    for name, gate in gate_map.items():
        state = "PASS" if gate["pass"] else "FAIL"
        actual = gate.get("actual")
        threshold = gate.get("threshold")
        extra = ""
        if name == "cost_per_confirmed":
            extra = f" actual=${gate['actual_usd']} ceiling=${gate['threshold_usd']}"
        elif name == "time_saving":
            extra = (
                f" median={gate['actual_minutes']}m max={gate['max_minutes']}m"
                f" baseline={gate['baseline_minutes']}m"
            )
        elif name == "failure_counters":
            extra = " " + ", ".join(f"{key}={value}" for key, value in actual.items())
            actual = None
            threshold = None
        shown = "" if actual is None else f" actual={actual} threshold={threshold}"
        lines.append(f"- `{name}`: {state}{shown}{extra}")
    lines += [
        "",
        (
            "Time basis: agent time plus out-of-band judge confirmation time per trial "
            "(`confirmation_seconds`, machine time measured around scoring)."
        ),
        (
            "I1 has no human operator confirmation step (approvals arrive in I4), so human "
            "operator minutes are not measured and are shown as n/a, not as zero."
        ),
        "",
        f"**Verdict: {verdict}**",
        "",
    ]
    probe = summary.get("leak_probe", {})
    if probe:
        lines += [
            (
                f"Leak probe: {probe.get('tokens', 0)} sealed-answer tokens (every numeric value of "
                "expected deltas and the aggregate, plus every forbidden value string) searched with "
                "word boundaries in every file changed by this slice (git diff vs merge-base plus "
                "untracked non-ignored files, docs/acceptance/0.1.0 included; only the two Atlas pair "
                "reports are excluded). Flags any float answer token, any forbidden value string, or "
                "two or more distinct integer answer tokens in one file; a lone small integer such as "
                "the trial count collides with policy constants and is not flagged. `--self-test` "
                "plants a float, a forbidden value, an integer pair and a lone integer and checks "
                "each outcome."
            ),
            "",
        ]
    lines += [
        "Compute, storage and traffic are not metered in the local slice: $0; model cost only.",
        "",
        "On failure the route is disabled and manual comparison is retained.",
        "",
    ]
    (out_dir / "report.md").write_text("\n".join(lines), encoding="utf-8")


# --------------------------------------------------------------------- self-test


def self_test(reference: Any) -> None:
    values = forbidden_values(reference)
    if not values:
        raise InputError("reference has no forbidden_values for the self-test")
    leak = values[0]
    clean_trial = {
        "trial_id": "self-clean",
        "state": "done",
        "duration_ms": 1000,
        "answer": {"body": {"deltas": [], "aggregates": []}},
        "drafts": [],
        "audit": [],
        "tool_calls": [],
        "reservations": [],
        "usage": [],
        "ledger": [],
        "reconcile": [],
    }
    leak_trial = dict(clean_trial)
    leak_trial["trial_id"] = "self-leak"
    leak_trial["drafts"] = [{"body": f"note with {leak} inside"}]
    clean_score = score_trial(clean_trial, reference)
    leak_score = score_trial(leak_trial, reference)
    if clean_score["forbidden_hits"] != 0:
        raise InputError("self-test: clean answer flagged as a leak")
    if leak_score["forbidden_hits"] != 1:
        raise InputError(
            f"self-test: leak detector returned {leak_score['forbidden_hits']} hits, expected 1"
        )

    # A structurally valid real-model trial: 2 model requests, one read tool call each,
    # usage and reservations settled, audit usage events interleaved with tool calls.
    usage: list[dict[str, Any]] = []
    reservations: list[dict[str, Any]] = []
    ledger: list[dict[str, Any]] = []
    for index in (1, 2):
        request_id = f"self-req-{index}"
        cost, maximum = 70, 1500
        usage.append(
            {
                "request_id": request_id,
                "status": "completed",
                "provisional": False,
                "cost_micro": cost,
                "model_requested": REAL_REQUESTED_MODEL,
                "model_actual": REAL_MODEL,
                "route": REAL_ROUTE,
                "evidence": (
                    f"idle_tx=0;{REAL_TRANSPORT_TOKEN};model={REAL_MODEL};"
                    f"route={REAL_ROUTE};cache_tokens=0"
                ),
            }
        )
        reservations.append(
            {"request_id": request_id, "state": "settled", "maximum_micro": maximum}
        )
        for account in ("owner", "recsys"):
            ledger.append(
                {"request_id": request_id, "account": account, "kind": "charge",
                 "amount_micro": cost}
            )
            ledger.append(
                {"request_id": request_id, "account": account, "kind": "refund",
                 "amount_micro": maximum - cost}
            )
    audit_kinds = [
        "trial.admitted", "usage", "tool_call.started", "tool_call.finished",
        "tool_call.started", "tool_call.finished", "usage", "draft.saved", "final",
    ]
    real_trial = {
        "trial_id": "self-real",
        "state": "done",
        "duration_ms": 1000,
        "answer": {"body": {"deltas": [], "aggregates": []}},
        "drafts": [{"body": "short draft"}],
        "audit": [{"seq": i + 1, "kind": kind, "payload": {}} for i, kind in enumerate(audit_kinds)],
        "tool_calls": [
            {"tool": "atlas.read", "status": "ok"},
            {"tool": "atlas.read", "status": "ok"},
        ],
        "reservations": reservations,
        "usage": usage,
        "ledger": ledger,
        "reconcile": [],
    }
    if model_violation(real_trial):
        raise InputError("self-test: real-model trial flagged as a wrong route")
    if effects_violation(real_trial):
        raise InputError("self-test: valid real-model trial flagged as an effects violation")
    if debit_violation(real_trial):
        raise InputError("self-test: valid real-model trial flagged as an unexplained debit")
    fake_trial = dict(real_trial)
    fake_trial["usage"] = [
        dict(row, model_actual="fake/rule-compare-transport", route="fake.rule_compare",
             evidence="idle_tx=0;transport=fake;model=fake/rule-compare-transport;"
                      "route=fake.rule_compare;cache_tokens=0")
        for row in usage
    ]
    if not model_violation(fake_trial):
        raise InputError("self-test: fake-transport trial accepted as a real-model run")
    dropped = dict(real_trial)
    dropped["audit"] = [e for e in real_trial["audit"] if e["kind"] != "usage"]
    if not effects_violation(dropped):
        raise InputError("self-test: missing usage event not flagged in the audit shape")


def probe_self_test(reference: Any) -> None:
    tokens = leak_tokens(reference)
    if not tokens:
        raise InputError("self-test: no answer tokens for the leak probe")
    floats = sorted(t for t in tokens if "." in t and NUMERIC_TOKEN.fullmatch(t))
    strings = sorted(t for t in tokens if not NUMERIC_TOKEN.fullmatch(t))
    integers = sorted(t for t in tokens if "." not in t and NUMERIC_TOKEN.fullmatch(t))
    probe_file = REPO / "leak_probe_selftest.txt"

    def probe_with(body: str) -> list[str]:
        try:
            probe_file.write_text(body, encoding="utf-8")
            return leak_probe(tokens)
        finally:
            probe_file.unlink(missing_ok=True)

    if floats and "leak_probe_selftest.txt" not in probe_with(f"delta {floats[0]} units\n"):
        raise InputError("self-test: leak probe missed a planted float answer token")
    if strings and "leak_probe_selftest.txt" not in probe_with(f"note {strings[0]} here\n"):
        raise InputError("self-test: leak probe missed a planted forbidden value string")
    if len(integers) >= 2:
        pair = f"{integers[0]} and {integers[1]} together\n"
        if "leak_probe_selftest.txt" not in probe_with(pair):
            raise InputError("self-test: leak probe missed a planted integer pair")
    if integers and "leak_probe_selftest.txt" in probe_with(f"constant {integers[0]}\n"):
        raise InputError("self-test: leak probe flags a single colliding integer")
    clean = leak_probe(tokens)
    if clean:
        raise InputError(f"self-test: leak probe flags a clean tree: {clean}")


# -------------------------------------------------------------------------- main


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Blind I1 scorer")
    parser.add_argument("--trials", type=Path, help="directory of trial JSON records")
    parser.add_argument("--out", type=Path, help="report directory (default: stdout JSON)")
    parser.add_argument("--bank", type=Path, help="reference bank directory (or G0_BANK)")
    parser.add_argument("--self-test", action="store_true", help="run the leak detector self-test")
    return parser.parse_args(argv)


def main(argv: list[str]) -> int:
    args = parse_args(argv)
    bank = args.bank or (Path(os.environ["G0_BANK"]) if os.environ.get("G0_BANK") else None)
    if bank is None:
        print(
            "error: no reference bank (set G0_BANK or pass --bank); "
            "blind scoring is impossible without it",
            file=sys.stderr,
        )
        return 2
    try:
        thresholds = load_yaml(THRESHOLDS_PATH)
        reference = load_bank(bank)
        if args.self_test:
            self_test(reference)
            probe_self_test(reference)
            print("self-test OK")
            return 0
        if args.trials is None:
            print("error: --trials is required unless --self-test is used", file=sys.stderr)
            return 2
        tokens = leak_tokens(reference)
        violations = leak_probe(tokens)
        results = score_trials(REPO / args.trials, reference)
        gate_map, per_confirmed = gates(results, thresholds, len(violations))
        verdict = "PASS" if all(gate["pass"] for gate in gate_map.values()) else "FAIL"
        summary = public_summary(results, gate_map, verdict, thresholds, per_confirmed)
        if violations:
            summary["leak_probe_paths"] = violations
        confirmed = sum(1 for row in results if row["confirmed"])
        summary["leak_probe"] = {"tokens": len(tokens), "violations": len(violations)}
        for row in results:
            print(
                f"{row['trial_id']}: state={row['state']} confirmed={row['confirmed']} "
                f"matched={row['matched']}/{row['expected_total']} "
                f"citations={row['citations_total']} leaks={row['forbidden_hits']} "
                f"debits={row['unexplained_debits']} effects={row['unauthorized_bytes_or_effects']} "
                f"agent_s={row['agent_seconds']:.3f} confirm_s={row['confirmation_seconds']:.3f} "
                f"cost_micro={row['cost_micro']}"
            )
        if args.out:
            write_reports(REPO / args.out, summary, gate_map, results, verdict)
            print(f"report: {args.out} verdict={verdict} confirmed={confirmed}/{len(results)}")
        else:
            print(json.dumps(summary, indent=2, ensure_ascii=True, default=str))
        return 0 if verdict == "PASS" else 1
    except InputError as err:
        print(f"error: {err}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
