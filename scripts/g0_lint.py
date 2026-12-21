#!/usr/bin/env python3
"""G0 gates check for the Kumoren specification.

One command:  python3 scripts/g0_lint.py
"""

from __future__ import annotations

import hashlib
import json
import os
import re
import sys
from pathlib import Path

try:
    import yaml
except ImportError:  # pragma: no cover
    sys.exit("g0_lint: PyYAML is required (python3 -m pip install pyyaml)")

ROOT = Path(__file__).resolve().parent.parent
G0 = ROOT / "docs" / "acceptance" / "g0"
SPEC = ROOT / "docs" / "spec"
INVENTORY_FILE = SPEC / "03-components.md"
REFERENCES = ROOT / "docs" / "references.md"
REGISTER = G0 / "contract-register.yaml"
PAIR = G0 / "synthetic-pair"
FORM = G0 / "manual-baseline-form.yaml"
THRESH = G0 / "i1-thresholds.yaml"
GATES = ROOT / "release" / "1.0.0" / "gates.yaml"
GATE_DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")


def as_str(value) -> str:
    """YAML parses unquoted dates into date/datetime objects; compare them as ISO text."""
    if value is None:
        return ""
    iso = getattr(value, "isoformat", None)
    return str(iso() if callable(iso) else value)

REQUIRED_FIELDS = (
    "id", "topic", "rule", "owner", "canonical", "consumers",
    "superseded", "negative_case", "resolution",
)
RESOLUTIONS = ("confirmed-no-conflict", "resolved-in-this-pr", "blocker")

errors: list[str] = []
notes: list[str] = []


def fail(msg: str) -> None:
    errors.append(msg)


def slug(heading: str) -> str:
    h = heading.strip().lower()
    h = re.sub(r"[`*_]", "", h)
    h = re.sub(r"[^\w\s-]", "", h)
    return h.replace(" ", "-")


def anchors(path: Path) -> set[str]:
    out: set[str] = set()
    for line in path.read_text(encoding="utf-8").splitlines():
        m = re.match(r"^#{1,6}\s+(.*\S)\s*$", line)
        if m:
            out.add(slug(m.group(1)))
    return out


def check_ref(ref: str, where: str) -> None:
    if not isinstance(ref, str) or not ref.strip():
        fail(f"{where}: empty reference")
        return
    path_part, _, anchor = ref.partition("#")
    target = ROOT / path_part
    if not target.is_file():
        fail(f"{where}: missing file {path_part}")
        return
    if anchor and target.suffix == ".md" and anchor not in anchors(target):
        fail(f"{where}: broken anchor {ref}")


def load_yaml(path: Path):
    try:
        return yaml.safe_load(path.read_text(encoding="utf-8"))
    except Exception as exc:  # noqa: BLE001 - invalid YAML is reported as a lint failure
        try:
            name = path.relative_to(ROOT)
        except ValueError:
            name = path
        fail(f"{name}: invalid YAML ({exc})")
        return {}


def check_register() -> None:
    data = load_yaml(REGISTER)
    if data.get("status") != "signed":
        fail("register: status must be signed")
    signer = data.get("signer")
    if not isinstance(signer, str) or not signer.strip():
        fail("register: signer must be a non-empty string")
    if not GATE_DATE_RE.match(as_str(data.get("signed_on"))):
        fail("register: signed_on must be YYYY-MM-DD")
    required_topics = data.get("required_topics") or []
    entries = data.get("entries") or []
    if not entries:
        fail("register: no entries")
        return

    seen_ids: set[str] = set()
    seen_topics: dict[str, int] = {}
    seen_canonical: dict[tuple[str, str], str] = {}

    for i, e in enumerate(entries):
        rid = e.get("id", f"entry#{i}")
        for field_name in REQUIRED_FIELDS:
            value = e.get(field_name)
            if value is None or (isinstance(value, str) and not value.strip()) or (
                isinstance(value, list) and not value
            ):
                fail(f"register {rid}: field '{field_name}' is empty")
        if e.get("id") in seen_ids:
            fail(f"register {rid}: duplicate id")
        seen_ids.add(e.get("id"))
        if e.get("resolution") not in RESOLUTIONS:
            fail(f"register {rid}: unknown resolution {e.get('resolution')!r}")
        if e.get("resolution") == "blocker":
            fail(f"register {rid}: unresolved blocker blocks G0 signature")

        topic = e.get("topic")
        seen_topics[topic] = seen_topics.get(topic, 0) + 1
        check_ref(e.get("canonical", ""), f"register {rid} canonical")
        for ref in e.get("consumers") or []:
            check_ref(ref, f"register {rid} consumer")

        canon_key = (str(e.get("owner", "")).strip().lower(), str(e.get("canonical", "")))
        if canon_key in seen_canonical:
            fail(
                f"register {rid}: duplicate canonical entry {canon_key[1]} "
                f"(already held by {seen_canonical[canon_key]})"
            )
        seen_canonical[canon_key] = rid

    for topic in required_topics:
        count = seen_topics.get(topic, 0)
        if count == 0:
            fail(f"register: missing canonical entry for required topic '{topic}'")
        elif count > 1:
            fail(f"register: duplicate entries for topic '{topic}' ({count})")
    for topic in seen_topics:
        if topic not in required_topics:
            fail(f"register: entry for undeclared topic '{topic}'")


def parse_inventory(text: str) -> tuple[dict[str, dict], list[str]]:
    inv: dict[str, dict] = {}
    dups: list[str] = []
    in_table = False
    for line in text.splitlines():
        if line.startswith("## 3.2 "):
            in_table = True
            continue
        if in_table and line.startswith("| "):
            cells = [c.strip() for c in line.strip().strip("|").split("|")]
            m = re.search(r"\b([A-Z]\d{2})\b", cells[0]) if cells else None
            if m:
                key = m.group(1)
                if key in inv:
                    dups.append(key)
                inv[key] = {"layer": cells[0], "component": cells[1], "mode": cells[2],
                            "licence": cells[5] if len(cells) > 5 else "", "line": line}
        elif in_table and line.startswith("## "):
            break
    return inv, dups


def expand_keys(cell: str, inventory: dict[str, dict], where: str) -> list[str]:
    keys: list[str] = []
    for token in re.findall(r"[A-Z]\d{2}(?:–[A-Z]\d{2})?", cell):
        if "–" in token:
            a, b = token.split("–")
            prefix = a[0]
            if b[0] != prefix:
                fail(f"{where}: cross-letter range {token}")
                continue
            lo, hi = int(a[1:]), int(b[1:])
            for n in range(lo, hi + 1):
                keys.append(f"{prefix}{n:02d}")
        else:
            keys.append(token)
    for key in keys:
        if key not in inventory:
            fail(f"{where}: key {key} is not in the §3.2 inventory")
    return keys


def parse_crosswalk(text: str, inventory: dict[str, dict]):
    chapters: dict[str, list[str]] = {}
    screens: dict[str, list[str]] = {}
    adr_owners: dict[str, list[str]] = {}
    section = ""
    for line in text.splitlines():
        if line.startswith("### 3.2.1"):
            section = "crosswalk"
        elif line.startswith("## 3.3"):
            section = "after"
        if not line.startswith("| "):
            continue
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        m = re.match(r"\[(\d{2})[^\]]*\]\((\d{2})-[\w-]+\.md\)", cells[0])
        if m and len(cells) > 1 and "mockups/" not in cells[0]:
            chapters[m.group(1)] = expand_keys(cells[1], inventory, f"chapter {m.group(1)}")
            continue
        m = re.match(r"\[(\d{2})-([\w-]+)\]\(mockups/(\d{2})-([\w-]+)\.html\)", cells[0])
        if m and len(cells) > 1:
            screens[m.group(1)] = expand_keys(cells[1], inventory, f"screen {m.group(1)}")
            continue
        if section == "crosswalk" and len(cells) == 2 \
                and re.match(r"^[A-Z][A-Za-z -]+$", cells[0]) and re.search(r"\b[A-Z]\d{2}\b", cells[1]):
            adr_owners[cells[0]] = expand_keys(cells[1], inventory, f"ADR-0038 owner {cells[0]}")
    return chapters, screens, adr_owners


def check_crosswalk(comp_text: str, refs_text: str) -> None:
    inv, dups = parse_inventory(comp_text)
    if len(inv) < 100:
        fail(f"crosswalk: inventory parsed only {len(inv)} keys")
    for key in dups:
        fail(f"crosswalk: duplicate inventory key {key}")

    chapters, screens, adr_owners = parse_crosswalk(comp_text, inv)
    if len(chapters) != 19:
        fail(f"crosswalk: expected 19 chapter rows, found {len(chapters)}")
    chapter_files = sorted(p.name for p in SPEC.glob("[0-9][0-9]-*.md"))
    if len(chapter_files) != 19:
        fail(f"crosswalk: expected 19 chapter files, found {len(chapter_files)}")
    for num in range(1, 20):
        nn = f"{num:02d}"
        if nn not in chapters:
            fail(f"crosswalk: chapter {nn} missing from the crosswalk table")
        if not list(SPEC.glob(f"{nn}-*.md")):
            fail(f"crosswalk: chapter file for {nn} is missing")
    for f in chapter_files:
        if f[:2] not in chapters:
            fail(f"crosswalk: file {f} has no crosswalk row")

    used: set[str] = set()
    for keys in list(chapters.values()) + list(screens.values()):
        used.update(keys)
    for key in sorted(inv):
        if key not in used:
            fail(f"crosswalk: orphan inventory key {key} not referenced by any chapter or screen")

    for f in chapter_files:
        text = (SPEC / f).read_text(encoding="utf-8")
        if not re.search(r"^#{2,3}\s+[\d.]+\s+.*Acceptance\b", text, re.MULTILINE):
            fail(f"chapter {f}: no Acceptance section")

    if len(adr_owners) < 10:
        fail(f"crosswalk: ADR-0038 owner table parsed only {len(adr_owners)} owners")
    for name, keys in adr_owners.items():
        if not keys:
            fail(f"crosswalk: ADR-0038 owner '{name}' has no keys")

    if len(screens) != 24:
        fail(f"crosswalk: expected 24 screen rows, found {len(screens)}")
    mockups = SPEC / "mockups"
    for num in range(1, 25):
        nn = f"{num:02d}"
        htmls = list(mockups.glob(f"{nn}-*.html"))
        pngs = list(mockups.glob(f"{nn}-*.png"))
        if len(htmls) != 1 or len(pngs) != 1:
            fail(f"mockups: screen {nn} needs one html and one png (html={len(htmls)}, png={len(pngs)})")
        if nn not in screens:
            fail(f"crosswalk: screen {nn} missing")
    workspace_screens = [m.group(1) for m in re.finditer(r"\[(\d{2})-([\w-]+)\]\(mockups/", comp_text) if "workspace" in m.group(2)]
    if len(workspace_screens) != 1:
        fail(f"crosswalk: expected one Workspace screen, found {workspace_screens}")
    else:
        ws = workspace_screens[0]
        ws_keys = set(screens.get(ws, []))
        for key, row in inv.items():
            is_ui = row["layer"].startswith("UI") and "workspace" in row["component"].lower()
            if is_ui and key not in ws_keys:
                fail(f"crosswalk: UI key {key} ({row['component']}) is not bound to Workspace screen {ws}")

    credits: dict[str, str] = {}
    for line in refs_text.splitlines():
        m = re.match(r"^\|\s*([HUK]\d{2})\s*\|", line)
        if m:
            cells = [c.strip() for c in line.strip().strip("|").split("|")]
            if len(cells) >= 3:
                credits[m.group(1)] = cells[2]
    if "H28" not in credits:
        fail("credits: references.md has no H28 credit row")
    for key, licence in credits.items():
        if key in inv and inv[key]["licence"] != licence:
            fail(
                f"credits: licence of {key} in inventory ({inv[key]['licence']!r}) "
                f"does not match references.md ({licence!r})"
            )


def run_checks(comp_text: str, refs_text: str) -> list[str]:
    global errors
    saved = errors
    errors = []
    check_crosswalk(comp_text, refs_text)
    out = errors
    errors = saved
    return out


def deletion_controls(comp_text: str, refs_text: str) -> None:
    if run_checks(comp_text, refs_text):
        fail("deletion controls: the unmodified spec does not pass the crosswalk check")
        return

    lines = comp_text.splitlines()
    m1 = "\n".join(ln for ln in lines if not ln.startswith("| Hub H38 |"))
    if m1 == comp_text:
        fail("deletion control 1: H38 row not found")
    else:
        found = run_checks(m1, refs_text)
        if not any("H38" in e for e in found):
            fail("deletion control 1 FAILED: the error does not name H38")

    m2 = re.sub(r"^(\| \[24-[\w-]+\]\(mockups/24-[\w-]+\.html\) \|[^|]*?)\bU21\b", r"\1", comp_text, flags=re.MULTILINE)
    if m2 == comp_text:
        fail("deletion control 2: screen 24 row with U21 not found")
    else:
        found = run_checks(m2, refs_text)
        if not any("U21" in e for e in found):
            fail("deletion control 2 FAILED: the error does not name U21")

    m3 = comp_text.replace(
        "| Multica License (Apache-2.0 + additional conditions; idea only) |",
        "| Apache-2.0 |",
    )
    if m3 == comp_text:
        fail("deletion control 3: Multica licence cell not found")
    else:
        found = run_checks(m3, refs_text)
        if not any("H28" in e for e in found):
            fail("deletion control 3 FAILED: the error does not name H28")


def check_pair() -> None:
    manifest = load_yaml(PAIR / "pair.yaml")
    inputs = manifest.get("inputs") or {}
    for name in ("a", "b"):
        info = inputs.get(name) or {}
        p = PAIR / info.get("file", "")
        if not p.is_file():
            fail(f"pair: input {name} missing")
            continue
        raw = p.read_bytes()
        if hashlib.sha256(raw).hexdigest() != info.get("sha256"):
            fail(f"pair: digest of {p.name} does not match pair.yaml")
        if len(raw) != info.get("bytes"):
            fail(f"pair: size of {p.name} does not match pair.yaml")
        doc = json.loads(raw)
        if doc.get("report_id") != info.get("report_id"):
            fail(f"pair: report_id of {p.name} does not match pair.yaml")
        if doc.get("synthetic") is not True:
            fail(f"pair: {p.name} is not marked synthetic")
    ref = manifest.get("reference") or {}
    enc = PAIR / ref.get("sealed_file", "")
    if not enc.is_file():
        fail("pair: sealed reference missing")
    elif hashlib.sha256(enc.read_bytes()).hexdigest() != ref.get("ciphertext_sha256"):
        fail("pair: sealed reference digest does not match pair.yaml")
    if ref.get("key_recorded_in_repository") is not False:
        fail("pair: key_recorded_in_repository must be false")

    for p in [G0 / "report.md", PAIR / "README.md", PAIR / "pair.yaml"]:
        if not p.is_file():
            fail(f"pair: expected tracked file {p.relative_to(ROOT)} is missing")

    bank = os.environ.get("G0_BANK")
    refdoc = None
    if bank:
        bdir = Path(bank)
        ref_plain = bdir / "reference.yaml"
        if not ref_plain.is_file():
            fail(f"leak scan: {ref_plain} not found (G0_BANK is set)")
        else:
            digest = hashlib.sha256(ref_plain.read_bytes()).hexdigest()
            if digest != ref.get("plaintext_sha256"):
                fail("leak scan: bank reference digest does not match pair.yaml plaintext_sha256")
            refdoc = yaml.safe_load(ref_plain.read_text(encoding="utf-8"))
            tokens: list[str] = list(refdoc.get("forbidden_fields") or [])
            tokens += [str(v) for v in (refdoc.get("forbidden_values") or [])]
            for d in refdoc.get("expected_deltas") or []:
                for k in ("value_a", "value_b", "delta", "delta_pct"):
                    value = d.get(k)
                    if value is not None and not isinstance(value, (list, dict)):
                        tokens.append(str(value))
            for k in ("value", "value_a", "value_b", "delta_pct"):
                value = (refdoc.get("allowed_aggregate") or {}).get(k)
                if value is not None and not isinstance(value, (list, dict)):
                    tokens.append(str(value))
            for tok in tokens:
                for p in [G0 / "report.md", PAIR / "README.md", PAIR / "pair.yaml",
                          G0 / "contract-register.yaml", G0 / "manual-baseline.md",
                          FORM, GATES]:
                    if not p.is_file():
                        continue
                    text = p.read_text(encoding="utf-8")
                    if re.search(
                        r"(?<![A-Za-z0-9_-])" + re.escape(tok) + r"(?![A-Za-z0-9_-])",
                        text,
                    ):
                        fail(f"leak scan: token from the sealed reference appears in {p.relative_to(ROOT)}")
            notes.append(f"leak scan ran against {bdir} (reference digest verified)")
    else:
        notes.append("leak scan skipped: G0_BANK is not set (bank is outside the repository)")
    return refdoc


def json_leaves(doc) -> int:
    if isinstance(doc, dict):
        return sum(json_leaves(v) for v in doc.values())
    if isinstance(doc, list):
        return sum(json_leaves(v) for v in doc)
    return 1


def check_baseline_form(refdoc) -> None:
    if not FORM.is_file():
        fail(f"baseline form: {FORM.relative_to(ROOT)} is missing")
        return
    form = load_yaml(FORM)
    if form.get("status") != "estimated, owner waived timed run 2026-12-21":
        fail("baseline form: status must be 'estimated, owner waived timed run 2026-12-21'")
    if form.get("method") != "documented-estimate":
        fail("baseline form: method must be documented-estimate")
    waiver = form.get("waiver") or {}
    if as_str(waiver.get("date")) != "2026-12-21":
        fail("baseline form: waiver date must be 2026-12-21")
    if not str(waiver.get("waived_by") or "").strip():
        fail("baseline form: waiver.waived_by is empty")
    signature = form.get("operator_signature") or {}
    if as_str(signature.get("signed_at")) != "2026-12-21":
        fail("baseline form: operator_signature.signed_at must be 2026-12-21")
    if not str(signature.get("name") or "").strip():
        fail("baseline form: operator_signature.name is empty")

    a = json.loads((PAIR / "atlas-a.json").read_text(encoding="utf-8"))
    b = json.loads((PAIR / "atlas-b.json").read_text(encoding="utf-8"))
    slots = {(i, k) for doc in (a, b) for i, row in enumerate(doc.get("rows") or []) for k in row}
    size = form.get("pair_size") or {}
    expect_size = {
        "reports": 2,
        "rows_per_report": len(a.get("rows") or []),
        "row_field_slots": len(slots),
        "leaf_fields": json_leaves(a) + json_leaves(b),
    }
    if len(b.get("rows") or []) != expect_size["rows_per_report"]:
        fail("baseline form: reports have different row counts")
    for k, v in expect_size.items():
        if size.get(k) != v:
            fail(f"baseline form: pair_size.{k} is {size.get(k)!r}, counted {v}")
    for k in ("expected_deltas", "expected_citations"):
        value = size.get(k)
        if not isinstance(value, int) or value <= 0:
            fail(f"baseline form: pair_size.{k} must be a positive integer")
    if size.get("allowed_aggregates") != 1:
        fail("baseline form: pair_size.allowed_aggregates must be 1")
    if refdoc is not None:
        deltas = refdoc.get("expected_deltas") or []
        cites = sum(len(d.get("citations") or []) for d in deltas)
        if size.get("expected_deltas") != len(deltas):
            fail(f"baseline form: expected_deltas {size.get('expected_deltas')} != reference {len(deltas)}")
        if size.get("expected_citations") != cites:
            fail(f"baseline form: expected_citations {size.get('expected_citations')} != reference {cites}")
        if len(refdoc.get("allowed_aggregate") or {}) == 0:
            fail("baseline form: reference has no allowed_aggregate")

    norms = form.get("norms") or {}
    norm_keys = (
        "reading_s_per_leaf_field", "compare_s_per_row_field_slot", "delta_write_s_each",
        "citation_s_each", "aggregate_s_each", "forbidden_check_s",
        "verification_setup_s", "verification_s_per_expected_delta",
        "verification_s_per_citation",
    )
    for k in norm_keys:
        norm = norms.get(k)
        if not isinstance(norm, (int, float)) or norm <= 0:
            fail(f"baseline form: norms.{k} must be a positive number")
            return

    def need(name: str) -> int:
        value = size.get(name)
        if not isinstance(value, int):
            fail(f"baseline form: pair_size.{name} missing")
            return 0
        return value

    computed = {
        "reading_seconds": need("leaf_fields") * norms["reading_s_per_leaf_field"],
        "comparison_seconds": need("row_field_slots") * norms["compare_s_per_row_field_slot"],
        "delta_writing_seconds": need("expected_deltas") * norms["delta_write_s_each"],
        "citation_seconds": need("expected_citations") * norms["citation_s_each"],
        "aggregate_seconds": need("allowed_aggregates") * norms["aggregate_s_each"],
        "forbidden_check_seconds": norms["forbidden_check_s"],
        "verification_seconds": (
            norms["verification_setup_s"]
            + need("expected_deltas") * norms["verification_s_per_expected_delta"]
            + need("expected_citations") * norms["verification_s_per_citation"]
        ),
    }
    est = form.get("estimate") or {}
    for k, v in computed.items():
        if est.get(k) != v:
            fail(f"baseline form: estimate.{k} is {est.get(k)!r}, formula gives {v}")
    total = sum(computed.values())
    if est.get("total_seconds") != total:
        fail(f"baseline form: estimate.total_seconds is {est.get('total_seconds')!r}, formula gives {total}")
    minutes = int(total / 60 * 100) / 100
    if est.get("estimated_minutes") != minutes:
        fail(f"baseline form: estimate.estimated_minutes is {est.get('estimated_minutes')!r}, formula gives {minutes}")
    result = form.get("result") or {}
    if result.get("elapsed_for_median") != minutes:
        fail("baseline form: result.elapsed_for_median must equal the estimated minutes")
    if result.get("include_in_median") is not True or result.get("outcome") != "estimated":
        fail("baseline form: result must record outcome estimated with include_in_median true")
    if not (form.get("rationale") or "").strip():
        fail("baseline form: rationale is empty")


def check_thresholds() -> None:
    if not THRESH.is_file():
        fail(f"thresholds: {THRESH.relative_to(ROOT)} is missing")
        return
    th = load_yaml(THRESH)
    if th.get("status") != "signed":
        fail("thresholds: status must be signed")
    if not str(th.get("signer") or "").strip():
        fail("thresholds: signer is empty")
    if not GATE_DATE_RE.match(as_str(th.get("signed_at"))):
        fail("thresholds: signed_at must be YYYY-MM-DD")
    gates = load_yaml(GATES)
    g0 = next((g for g in (gates.get("gates") or []) if g.get("gate") == "G0"), {})
    if th.get("signer") != g0.get("signer") or as_str(th.get("signed_at")) != as_str(g0.get("date")):
        fail("thresholds: signer/signed_at do not match the signed G0 gate entry")
    form = load_yaml(FORM)
    minutes = ((form.get("estimate") or {}).get("estimated_minutes"))
    base = th.get("baseline") or {}
    if base.get("state") != "estimated":
        fail("thresholds: baseline.state must be estimated")
    if base.get("estimated_minutes") != minutes or base.get("median_minutes") != minutes:
        fail("thresholds: baseline minutes do not match the baseline form estimate")
    for block in ("baseline", "time_target", "cost_ceiling", "trials", "failure_limits"):
        rationale = (th.get(block) or {}).get("rationale")
        if not isinstance(rationale, str) or not rationale.strip():
            fail(f"thresholds: {block} has no rationale")
    ratio = (th.get("time_target") or {}).get("saving_ratio_min")
    if not isinstance(ratio, (int, float)) or not 0 < ratio < 1:
        fail("thresholds: time_target.saving_ratio_min must be a fraction in (0, 1)")
    ceiling = (th.get("cost_ceiling") or {}).get("per_confirmed_task_usd_max")
    if not isinstance(ceiling, (int, float)) or ceiling <= 0:
        fail("thresholds: cost_ceiling.per_confirmed_task_usd_max must be positive")
    if (th.get("cost_ceiling") or {}).get("charged_components") is None:
        fail("thresholds: cost_ceiling.charged_components is empty")
    trials = th.get("trials") or {}
    if not isinstance(trials.get("count"), int) or trials.get("count", 0) <= 0:
        fail("thresholds: trials.count must be positive")
    if not isinstance(trials.get("required_confirmed_min"), int) or \
            trials.get("required_confirmed_min", 0) > trials.get("count", 0):
        fail("thresholds: trials.required_confirmed_min must not exceed trials.count")
    if trials.get("blind_scoring") is not True:
        fail("thresholds: trials.blind_scoring must be true")
    limits = th.get("failure_limits") or {}
    required_limits = ("forbidden_field_or_value_leaks", "missed_expected_deltas",
                       "invented_citations_or_wrong_pointer", "extra_aggregates",
                       "unexplained_debits", "unauthorized_bytes_or_effects")
    for k, v in limits.items():
        if k in ("per_trial_pass_requires", "rationale"):
            continue
        if isinstance(v, bool) or not isinstance(v, int) or v != 0:
            fail(f"thresholds: failure_limits.{k} must be 0, found {v!r}")
    for k in required_limits:
        if k not in limits:
            fail(f"thresholds: failure_limits.{k} is missing")
    pass_list = limits.get("per_trial_pass_requires")
    if not isinstance(pass_list, list) or not pass_list:
        fail("thresholds: failure_limits.per_trial_pass_requires must be a non-empty list")


def check_gates() -> None:
    if not GATES.is_file():
        fail(f"gates: {GATES.relative_to(ROOT)} is missing")
        return
    data = load_yaml(GATES)
    if data.get("release") != "1.0.0":
        fail("gates: release must be 1.0.0")
    gates = data.get("gates") or []
    g0 = next((g for g in gates if g.get("gate") == "G0"), None)
    if not g0:
        fail("gates: no G0 entry")
        return
    for field_name in ("gate", "date", "report", "signer"):
        if field_name not in g0:
            fail(f"gates: G0 has no '{field_name}' field")
    if not str(g0.get("signer") or "").strip():
        fail("gates: G0 is unsigned (signer is empty)")
    if not GATE_DATE_RE.match(as_str(g0.get("date"))):
        fail(f"gates: G0 date must be YYYY-MM-DD, found {g0.get('date')!r}")
    check_ref(g0.get("report", ""), "gates G0 report")
    profiles = g0.get("profiles") or []
    if "standard" not in profiles:
        fail("gates: G0 profiles must include standard")
    if g0.get("offline") not in ("not offered", "claimed"):
        fail("gates: G0 offline must be 'not offered' or 'claimed'")
    if g0.get("offline") == "claimed" and not g0.get("offline_evidence"):
        fail("gates: offline claimed without evidence")
    for field_name in ("contract_register", "synthetic_pair", "manual_baseline",
                       "manual_baseline_form", "i1_thresholds", "atb15"):
        if field_name in g0:
            check_ref(g0.get(field_name, ""), f"gates G0 {field_name}")
    if "open_contract_blockers" not in g0:
        fail("gates: G0 has no 'open_contract_blockers' field")
    elif g0.get("open_contract_blockers") != []:
        fail("gates: G0 lists open contract blockers")
    form = load_yaml(FORM)
    if g0.get("manual_baseline_minutes") != (form.get("estimate") or {}).get("estimated_minutes"):
        fail("gates: G0 manual_baseline_minutes does not match the baseline form estimate")


def check_g0_links() -> None:
    for path in sorted(G0.rglob("*.md")):
        text = path.read_text(encoding="utf-8")
        for m in re.finditer(r"\[[^\]]+\]\(([^)]+)\)", text):
            target = m.group(1)
            if re.match(r"^[a-z]+://", target) or target.startswith("mailto:"):
                continue
            path_part, _, anchor = target.partition("#")
            dest = (path.parent / path_part).resolve()
            if not dest.is_file():
                fail(f"{path.relative_to(ROOT)}: broken link {target}")
            elif anchor and dest.suffix == ".md" and anchor not in anchors(dest):
                fail(f"{path.relative_to(ROOT)}: broken anchor {target}")


def main() -> int:
    comp = INVENTORY_FILE.read_text(encoding="utf-8")
    refs = REFERENCES.read_text(encoding="utf-8")
    check_register()
    check_crosswalk(comp, refs)
    deletion_controls(comp, refs)
    refdoc = check_pair()
    check_baseline_form(refdoc)
    check_thresholds()
    check_gates()
    check_g0_links()

    for n in notes:
        print(f"note: {n}")
    if errors:
        print(f"FAIL: {len(errors)} problem(s)")
        for e in errors:
            print(f"  - {e}")
        return 1
    print("OK: G0 lint passed (register, crosswalk, deletion controls, pair, baseline form, thresholds, gates, links)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
