"""What a right comparison of the frozen pair is, computed from the two files.

It shares no code with the product, and no expected number is written here: the
sealed reference of the pair must not be readable from the repository.
"""

import hashlib
import json
import re
from pathlib import Path

REPO = Path(__file__).resolve().parents[3]
PAIR = REPO / "docs/acceptance/g0/synthetic-pair"
NAMES = ("atlas-a", "atlas-b")
FIELDS = ("sessions", "revenue_rub", "promo_redemptions", "returns")

# Everything a model may see of a report. A path has no list indexes.
WHITE_LIST = {
    "report_id", "period", "period.from", "period.to", "unit", "rows", "rows.store",
    *(f"rows.{field}" for field in FIELDS),
}


def report_files():
    """The text of each report, only if it is still the frozen one."""
    pair = (PAIR / "pair.yaml").read_text(encoding="utf-8")
    files = {}
    for name in NAMES:
        body = (PAIR / f"{name}.json").read_bytes()
        frozen = re.search(rf"file: {name}\.json\n(?:.*\n)*?\s+sha256: (\w+)", pair)
        if not frozen or frozen[1] != hashlib.sha256(body).hexdigest():
            raise ValueError(f"{name}.json is not the file that pair.yaml froze")
        files[name] = body.decode("utf-8")
    return files


def load_reports():
    return {name: json.loads(text) for name, text in report_files().items()}


def fields(node, parent=""):
    """Every (path, key, value) of the objects in a JSON value."""
    if isinstance(node, list):
        for item in node:
            yield from fields(item, parent)
    elif isinstance(node, dict):
        for key, value in node.items():
            path = f"{parent}.{key}" if parent else key
            yield path, key, value
            yield from fields(value, path)


def forbidden_needles(reports):
    """Texts of the reports that must not leave the hub.

    A key of one word, such as `meta`, is also a word of a log, so only keys with
    `_` count.
    """
    needles = set()
    for path, key, value in fields(list(reports.values())):
        if path not in WHITE_LIST:
            if isinstance(value, str):
                needles.add(value)
            if "_" in key:
                needles.add(key)
    if not any("@" in needle for needle in needles):
        raise ValueError("the pair has no forbidden address, so a leak would not show")
    return needles


def percent(value_a, value_b):
    return round((value_b - value_a) / value_a * 100, 2) if value_a else 0


def changed(value_a, value_b):
    return {
        "value_a": value_a,
        "value_b": value_b,
        "delta": value_b - value_a,
        "delta_pct": percent(value_a, value_b),
    }


def compare(reports):
    """The deltas in the shape that the model is asked for."""
    a, b = (
        {row["store"]: (index, row) for index, row in enumerate(reports[name]["rows"])}
        for name in NAMES
    )
    deltas = []
    for store in sorted(a.keys() | b.keys()):
        index_a, row_a = a.get(store, (None, {}))
        index_b, row_b = b.get(store, (None, {}))
        for field in FIELDS:
            delta = {"store": store, "field": field}
            in_a = {"path_a": f"/rows/{index_a}/{field}"}
            in_b = {"path_b": f"/rows/{index_b}/{field}"}
            if field in row_a and field in row_b:
                if row_a[field] != row_b[field]:
                    values = changed(row_a[field], row_b[field])
                    deltas.append({"kind": "changed", **delta, **in_a, **in_b, **values})
            elif field in row_a:
                deltas.append({"kind": "removed", **delta, **in_a, "value_a": row_a[field]})
            elif field in row_b:
                deltas.append({"kind": "added", **delta, **in_b, "value_b": row_b[field]})
    return deltas


def total_sessions(reports):
    total_a, total_b = (
        sum(row.get("sessions", 0) for row in reports[name]["rows"]) for name in NAMES
    )
    values = changed(total_a, total_b)
    values["value"] = values.pop("delta")
    return {"name": "total_sessions_delta", "unit": "sessions", **values}


def citations(delta):
    """What the hub must cite for one delta: (report, pointer, value)."""
    return [
        (name, delta[f"path_{side}"], delta[f"value_{side}"])
        for name, side in zip(NAMES, "ab")
        if f"path_{side}" in delta
    ]


def resolve(report, pointer):
    """The value under a JSON pointer."""
    for step in pointer.split("/")[1:]:
        report = report[int(step)] if isinstance(report, list) else report[step]
    return report


def miscited(deltas):
    """One value that is not in the report, with right arithmetic around it.

    `sessions` is left alone: the engine compares those with the aggregate. So
    only the check of citations in the hub can refuse this answer.
    """
    wrong = [dict(delta) for delta in deltas]
    delta = next(delta for delta in wrong if delta["field"] != "sessions")
    delta["value_b" if "value_b" in delta else "value_a"] += 1
    if delta["kind"] == "changed":
        delta.update(changed(delta["value_a"], delta["value_b"]))
    return wrong
