# G0 report — text acceptance of the Kumoren specification

Gate: **G0 — text acceptance** (`docs/spec/16-acceptance-and-release.md` §16.2).
Release: `1.0.0` (first distribution release). Gate file: `release/1.0.0/gates.yaml`.
Status: **proposed for signature** — signer and date empty; the two preconditions still
open before the signature are listed below.

## What was checked

| §16.2 blocker | Artifact in this package | Result |
|---|---|---|
| Contract register: owner, canonical section, consumers, superseded text, negative case per disputed rule; lint | `contract-register.yaml` — 16 entries (CR-01…CR-16), one per required topic; `scripts/g0_lint.py` | lint exit 0 |
| Meaning comparison of active ADRs, chapters and fixtures; unresolved discrepancy blocks signature | §3.2.1 crosswalk of chapter 3 against all 19 chapters, 24 screens, ADR-0038 owners, `docs/references.md` licences; the one live discrepancy (two transaction owners H10/H16) fixed in this PR | 0 unresolved contract conflicts |
| Frozen synthetic Atlas pair (§16.2.1) with digests, expected deltas, citations, forbidden fields and one allowed aggregate | `synthetic-pair/pair.yaml`, `atlas-a.json`, `atlas-b.json`, sealed `reference.enc`; the expected deltas, citations, forbidden fields and aggregate live inside the sealed reference (plaintext and key in the G0 bank outside the repository), not in repository files | digests match; key not in repository |
| Timed manual baseline protocol and measurement form | `manual-baseline.md`, `manual-baseline-form.yaml` | protocol ready; measurement **not done** |
| I1 thresholds on signature (positive time saving target, per-confirmed-task cost ceiling, trial counts, failure limits) | `i1-thresholds.yaml` — numbers with a rationale field each | proposed, signer/date empty |
| AT-B15 text: deletion controls, chapter acceptance lists, explicit §16.3 profile selection | `docs/spec/03-components.md` §3.2.1 (`AT-B15`); chosen profiles: `standard` mandatory, `offline` recorded as `not offered` | all three deletion controls fail the check as required |
| Gate record with gate/date/report/signer | `release/1.0.0/gates.yaml` | present, signer/date empty |

## Commands and results

Environment: Python 3 and PyYAML (the only non-stdlib import of the script).

- `python3 scripts/g0_lint.py` — **exit 0**, prints
  `OK: G0 lint passed (register, crosswalk, deletion controls, pair, gates, links)`.
  The script checks, in one run: register schema (required fields, unique ids, every
  required topic exactly once, no duplicate owner+canonical entry, known resolution, no
  `blocker` entry, every `file#anchor` reference resolves); crosswalk of §3.2/§3.2.1 (inventory
  keys with no duplicates, 19 chapter rows and 19 chapter files each with an Acceptance section,
  24 screens each with one html and one png, ADR-0038 owner table, no orphan inventory key, UI
  workspace keys bound to the Workspace screen, H28/H29 licences equal to `docs/references.md`);
  the three AT-B15 deletion controls as self-mutations; pair digests/sizes/report ids and the
  sealed reference digest; gates file fields and references; markdown links in this directory.
- Leak scan: `G0_BANK=/home/hun/.hermes/profiles/secretary/bank/kumoren-g0 python3 scripts/g0_lint.py`
  — **exit 0**. With `G0_BANK` set, the scan verifies the plaintext reference digest against
  `pair.yaml` and scans the six tracked files (`report.md`, `synthetic-pair/README.md`,
  `synthetic-pair/pair.yaml`, `contract-register.yaml`, `manual-baseline.md`,
  `release/1.0.0/gates.yaml`) for token classes: forbidden field names, forbidden value
  strings, expected delta values and delta figures, and the allowed aggregate values. Result:
  none of these tokens appears in those tracked files. Without `G0_BANK` the lint prints a
  note and skips only that scan (the bank is outside the repository).
- Deletion controls (AT-B15): removing the `Hub H38` inventory row; unlinking `U21` from the
  Workspace screen; replacing the Multica licence cell with plain `Apache-2.0` — each makes the
  crosswalk check fail on its own, and each control asserts that the reported error names the
  missing edge.

## Change made to the specification in this PR

The meaning comparison found one live contradiction of the kind §16.2 names as an example
(two owners of the PostgreSQL transaction boundary):

- `docs/spec/03-components.md` — H10 row amended: Ecto SQL supplies the transaction primitive
  that H16 uses, H16 owns the transaction boundary; §3.2.1 carries the same sentence; the
  completeness test is renamed to the AT-B15 deletion controls and the §3.10 acceptance step
  uses the same term.
- `docs/spec/16-acceptance-and-release.md` — crosswalk profile selection recorded explicitly:
  `standard` is mandatory, `offline` is listed only when claimed and is `not offered` here.

No other chapter or ADR needed an edit for the crosswalk to pass.

## Profile selection (§16.3)

| Profile | G0 decision |
|---|---|
| `standard` | mandatory, claimed |
| `offline` | `not offered` (not claimed; no offline archive requirement applies at this release) |

## Open preconditions to signature

1. **Timed manual baseline not measured.** The protocol and form are ready; a confirmed timed
   run of the operator on pair `SYN-ATLAS-2026-12` is required for the median M.
2. **I1 thresholds not signed.** Numbers with a rationale per number are proposed in
   `i1-thresholds.yaml`; signature follows the baseline measurement.

Unresolved contract conflicts: **none** (`open_contract_blockers: []` in the gate file; the
lint fails on any `blocker` entry).

After the owner signs: fill `signer` and `date` in `release/1.0.0/gates.yaml` (and `signer` /
`signed_at` in `i1-thresholds.yaml`), re-run the lint, and close the G0 card.
