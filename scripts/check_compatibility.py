#!/usr/bin/env python3
"""Validate compatibility.yaml against schemas/compatibility.schema.json (spec §18.8.3).

One command:  python3 scripts/check_compatibility.py
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

try:
    import yaml
    from jsonschema import Draft7Validator
except ImportError:  # pragma: no cover
    sys.exit("check_compatibility: pyyaml and jsonschema are required (pip install pyyaml jsonschema)")

ROOT = Path(__file__).resolve().parent.parent
MATRIX = ROOT / "compatibility.yaml"
SCHEMA_FILE = ROOT / "schemas" / "compatibility.schema.json"


def where(path) -> str:
    parts = [str(p) for p in path]
    return ".".join(parts) if parts else "<document>"


def schema_errors(data, schema) -> list[str]:
    validator = Draft7Validator(schema)
    found = sorted(validator.iter_errors(data), key=lambda e: [str(p) for p in e.absolute_path])
    return [f"{where(e.absolute_path)}: {e.message}" for e in found]


def semantic_errors(data) -> list[str]:
    out: list[str] = []
    distributions = data.get("distributions") if isinstance(data, dict) else None
    if not isinstance(distributions, dict):
        return out
    for name, entry in distributions.items():
        if not isinstance(entry, dict):
            continue
        base = f"distributions.{name}"
        version = entry.get("version")
        if version != name:
            out.append(f"{base}: version {version!r} does not match the distribution name {name!r}")
        rollback = entry.get("rollback_to")
        if isinstance(rollback, str) and rollback != "none" and rollback not in distributions:
            out.append(f"{base}: rollback_to {rollback!r} is not a released distribution")
    return out


def main() -> int:
    try:
        schema = json.loads(SCHEMA_FILE.read_text(encoding="utf-8"))
    except OSError as exc:
        print(f"{SCHEMA_FILE.relative_to(ROOT)}: {exc}")
        return 1
    except json.JSONDecodeError as exc:
        print(f"{SCHEMA_FILE.relative_to(ROOT)}: invalid JSON ({exc})")
        return 1

    try:
        data = yaml.safe_load(MATRIX.read_text(encoding="utf-8"))
    except OSError as exc:
        print(f"{MATRIX.relative_to(ROOT)}: {exc}")
        return 1
    except yaml.YAMLError as exc:
        print(f"{MATRIX.relative_to(ROOT)}: invalid YAML ({exc})")
        return 1

    errors = schema_errors(data, schema) + semantic_errors(data)
    if errors:
        print(f"FAIL: {len(errors)} problem(s) in compatibility.yaml")
        for message in errors:
            print(f"  - {message}")
        return 1

    count = len(data["distributions"])
    print(f"OK: compatibility.yaml is valid ({count} distributions)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
