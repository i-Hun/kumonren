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
from collections import Counter
from pathlib import Path
from typing import Any

import yaml

REPO = Path(__file__).resolve().parent.parent
THRESHOLDS_PATH = REPO / "docs/acceptance/g0/i1-thresholds.yaml"
PAIR_PATH = REPO / "docs/acceptance/g0/synthetic-pair/pair.yaml"

REAL_MODEL = "deepseek-v4-1-flash-economy-261214"
REAL_ENDPOINT = "https://ark.ap-southeast.bytepluses.com/api/v3"
KEY_ENV = "BYTEPLUS_API_KEY"
PAIR_SKIP = {
    "docs/acceptance/g0/synthetic-pair/atlas-a.json",
    "docs/acceptance/g0/synthetic-pair/atlas-b.json",
    "docs/acceptance/g0/synthetic-pair/reference.enc",
}
PCT_TOLERANCE = 0.005
REPORT_PATHS = {"atlas-a": "path_a", "atlas-b": "path_b"}
TIME_BASIS = (
    "agent time + out-of-band judge confirmation time per trial (confirmation_seconds, "
    "machine time measured around scoring); a comparison has no human confirmation step, "
    "so human operator minutes are not measured (n/a)"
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
    # product input, not slice code.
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


def rows(trial: dict[str, Any], key: str) -> list[dict[str, Any]]:
    return [row for row in (trial.get(key) or []) if isinstance(row, dict)]


def trial_body(trial: dict[str, Any]) -> dict[str, Any]:
    """The stored answer in the format of the reference, or {} without one answer."""
    answers = rows(trial, "answers")
    if len(answers) != 1:
        return {}
    try:
        body = json.loads(str(answers[0].get("body")))
    except ValueError:
        return {}
    if not isinstance(body, dict):
        return {}
    deltas = [with_paths(item) for item in (body.get("deltas") or []) if isinstance(item, dict)]
    return {**body, "deltas": deltas}


def with_paths(delta: dict[str, Any]) -> dict[str, Any]:
    """The hub cites {report, pointer, value}; the reference has paths and strings."""
    out = dict(delta)
    out["citations"] = []
    for citation in rows(delta, "citations"):
        report, pointer = citation.get("report"), citation.get("pointer")
        out["citations"].append(f"{report}.json#{pointer}")
        if report in REPORT_PATHS:
            out[REPORT_PATHS[report]] = pointer
            # The delta and its citation must give the same value.
            value_key = REPORT_PATHS[report].replace("path", "value")
            if delta.get(value_key) != citation.get("value"):
                out[value_key] = None
    return out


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
    parts = [str(answer.get(key)) for answer in rows(trial, "answers")
             for key in ("body", "private_draft")]
    parts += [json.dumps(event.get("facts"), ensure_ascii=False) for event in rows(trial, "audit")]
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
    """The hub writes exactly these events for a turn that ends with an answer."""
    kinds = [str(event.get("kind", "")) for event in rows(trial, "audit")]
    requests = len(rows(trial, "charges"))
    wanted = Counter({
        "turn.opened": 1,
        "turn.claimed": 1,
        "usage.reserved": requests,
        "usage.sent": requests,
        "usage.settled": requests,
        "tool.read": len(REPORT_PATHS),
        "turn.done": 1,
    })
    return (
        Counter(kinds) == wanted
        and kinds[:2] == ["turn.opened", "turn.claimed"]
        and kinds[-1] == "turn.done"
    )


def effects_violation(trial: dict[str, Any]) -> bool:
    reads = sorted(str(name) for name in (trial.get("reads") or []))
    answers = trial.get("answers") or []
    requests = len(rows(trial, "charges"))
    if str(trial.get("state", "")) != "done":
        # A turn that failed may have read less, never something else.
        return (
            bool(answers)
            or not set(reads) <= set(REPORT_PATHS)
            or len(rows(trial, "reservations")) > 4
        )
    return (
        len(answers) != 1
        or reads != sorted(REPORT_PATHS)
        or not 2 <= requests <= 4
        or not audit_done_ok(trial)
    )


def model_violation(trial: dict[str, Any]) -> bool:
    """Every request must go to the real provider and the one allowed model."""
    charges = rows(trial, "charges")
    return (
        trial.get("endpoint") != REAL_ENDPOINT
        or trial.get("provider_stand_in_requests") != 0
        or any(row.get("model_actual") != REAL_MODEL for row in charges)
        or any(row.get("route") != REAL_MODEL for row in rows(trial, "reservations"))
        or (str(trial.get("state", "")) == "done" and not charges)
    )


def request_cost(charge: dict[str, Any], price: dict[str, Any]) -> int:
    """`cost_micro` of packages/models: rounded up once, after the sum."""
    exact = charge["input_tokens"] * price["input"] + charge["output_tokens"] * price["output"]
    return -(-exact // 1_000_000)


def debit_violation(trial: dict[str, Any]) -> bool:
    """Every reservation is settled by one charge of the exact cost, and nothing else."""
    charges = rows(trial, "charges")
    reservations = {row["request_id"]: row for row in rows(trial, "reservations")}
    if sorted(row["request_id"] for row in charges) != sorted(reservations):
        return True
    for charge in charges:
        reservation = reservations[charge["request_id"]]
        cost = charge["cost_micro"]
        if (
            reservation["state"] != "settled"
            or cost != request_cost(charge, trial["price"])
            or not 0 < cost <= reservation["maximum_micro"]
        ):
            return True
    total = sum(charge["cost_micro"] for charge in charges)
    return trial["cost"] != {"settled_micro": total, "held_micro": 0}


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
    cost_micro = sum(int(row.get("cost_micro", 0)) for row in rows(trial, "charges"))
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
        "model": REAL_MODEL,
        "endpoint": REAL_ENDPOINT,
        "key_env": KEY_ENV,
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
            f"Model: `{REAL_MODEL}` at `{REAL_ENDPOINT}`, credential read from environment "
            f"variable `{KEY_ENV}` (only the name is in the repository)."
        ),
        (
            "Each trial is one turn of the product in Compose with a new engine and a new "
            "session (`test/scenarios/compare_reports/trials.py`). The `real_model_route` gate "
            "rejects a trial with another endpoint or model, or with a request to the stand-in "
            "provider."
        ),
        (
            "Agent loop: the model itself calls `atlas.read` through the hub; reports "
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
            "A comparison has no human confirmation step, so human "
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
                "untracked non-ignored files; only the two Atlas pair reports and the sealed "
                "reference are excluded). Flags any float answer token, any forbidden value string, or "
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


def valid_trial(reference: Any) -> dict[str, Any]:
    """A record of trials.py whose answer is the reference itself."""
    deltas = []
    for delta in expected_deltas(reference):
        public = {key: value for key, value in delta.items()
                  if key not in ("path_a", "path_b", "citations")}
        public["citations"] = [
            {"report": report, "pointer": delta[path],
             "value": delta[path.replace("path", "value")]}
            for report, path in REPORT_PATHS.items() if delta.get(path) is not None
        ]
        deltas.append(public)
    body = {"deltas": deltas, "aggregates": [allowed_aggregate(reference)]}
    price = {"input": 500_000, "output": 2_000_000}
    # An odd number of input tokens, so the cost is rounded up.
    charge = {"model_actual": REAL_MODEL, "input_tokens": 101, "output_tokens": 20,
              "cost_micro": 91}
    reservation = {"route": REAL_MODEL, "state": "settled", "maximum_micro": 1500}
    requests = ("self-req-1", "self-req-2")
    paid = ["usage.reserved", "usage.sent", "usage.settled"]
    kinds = ["turn.opened", "turn.claimed", *paid, "tool.read", "tool.read", *paid, "turn.done"]
    return {
        "trial_id": "self-valid",
        "state": "done",
        "code": None,
        "duration_ms": 1000,
        "endpoint": REAL_ENDPOINT,
        "answers": [{"body": json.dumps(body), "private_draft": "short draft"}],
        "audit": [{"kind": kind, "facts": {}} for kind in kinds],
        "reads": list(REPORT_PATHS),
        "reservations": [{"request_id": name, **reservation} for name in requests],
        "charges": [{"request_id": name, **charge} for name in requests],
        "price": price,
        "cost": {"settled_micro": 2 * charge["cost_micro"], "held_micro": 0},
        "provider_stand_in_requests": 0,
    }


def self_test(reference: Any) -> None:
    values = forbidden_values(reference)
    if not values:
        raise InputError("reference has no forbidden_values for the self-test")
    valid = valid_trial(reference)
    if not score_trial(valid, reference)["confirmed"]:
        raise InputError("self-test: a valid trial was not confirmed")

    def expect(counter: str, name: str, **changes: Any) -> None:
        score = score_trial({**valid, **changes}, reference)
        if score[counter] != 1 or score["confirmed"]:
            raise InputError(f"self-test: {name}: {counter}={score[counter]}, expected 1")

    def changed(key: str, **fields: Any) -> list[dict[str, Any]]:
        """The rows of the valid trial with other fields in the first one."""
        first, *others = valid[key]
        return [{**first, **fields}, *others]

    leak = f"note with {values[0]} inside"
    expect("forbidden_hits", "leak in the draft", answers=changed("answers", private_draft=leak))
    expect("forbidden_hits", "leak in the audit", audit=changed("audit", facts={"note": leak}))

    route = "route_or_transport_violations"
    expect(route, "another endpoint", endpoint="http://provider:8080/v1")
    expect(route, "a request to the stand-in", provider_stand_in_requests=1)
    expect(route, "another model", charges=changed("charges", model_actual="synthetic-model"))
    expect(route, "another route", reservations=changed("reservations", route="synthetic-model"))

    debit = "unexplained_debits"
    expect(debit, "an open reservation", reservations=changed("reservations", state="sent"))
    expect(debit, "a wrong cost", charges=changed("charges", output_tokens=21))
    expect(debit, "a missing charge", charges=valid["charges"][1:])
    expect(debit, "held money", cost={**valid["cost"], "held_micro": 1})

    effect = "unauthorized_bytes_or_effects"
    expect(effect, "a missing audit event", audit=valid["audit"][1:])
    expect(effect, "a report not read", reads=valid["reads"][1:])
    expect(effect, "a second answer", answers=valid["answers"] * 2)

    body = json.loads(valid["answers"][0]["body"])
    body["deltas"][0]["citations"][0]["pointer"] = "/rows/99/sessions"
    expect("wrong_pointer", "a wrong citation", answers=changed("answers", body=json.dumps(body)))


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
