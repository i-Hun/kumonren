# G0 report — text acceptance of the Kumoren specification

Gate: **G0 — text acceptance** (`docs/spec/16-acceptance-and-release.md` §16.2).
Release: `1.0.0` (first distribution release). Gate file: `release/1.0.0/gates.yaml`.
Status: **signed on 2026-12-21** by `Oleg Nagornyy (delegated: «просто делай работу», 2026-12-21)`.
No unresolved contract conflicts and no open preconditions remain; the next gate is I1
(`docs/acceptance/0.1.0/`, separate card).

> **Historical record.** PR #27 removed the G0 lint script and the specification chapters
> under `docs/spec/` ([ADR-0040](../../adr/0040-one-repository-gleam-only.md)). The commands
> and results below are as of the signature and cannot be rerun on the current tree.

## What was checked

| §16.2 blocker | Artifact in this package | Result |
|---|---|---|
| Contract register: owner, canonical section, consumers, superseded text, negative case per disputed rule; lint | `contract-register.yaml` — 16 entries (CR-01…CR-16), one per required topic; the G0 lint script | lint exit 0; register `status: signed` |
| Meaning comparison of active ADRs, chapters and fixtures; unresolved discrepancy blocks signature | §3.2.1 crosswalk of chapter 3 against all 19 chapters, 24 screens, ADR-0038 owners, `docs/references.md` licences; the one live discrepancy (two transaction owners H10/H16) fixed in this PR | 0 unresolved contract conflicts |
| Frozen synthetic Atlas pair (§16.2.1) with digests, expected deltas, citations, forbidden fields and one allowed aggregate | `synthetic-pair/pair.yaml`, `atlas-a.json`, `atlas-b.json`, sealed `reference.enc`; the expected deltas, citations, forbidden fields and aggregate live inside the sealed reference (plaintext and key in the G0 bank outside the repository), not in repository files | digests match; key not in repository |
| Manual baseline (protocol and measurement form) | `manual-baseline.md`, `manual-baseline-form.yaml` | **estimated, owner waived timed run 2026-12-21**: M = 10.53 min from the documented estimate |
| I1 thresholds on signature (positive time saving target, per-confirmed-task cost ceiling, trial counts, failure limits) | `i1-thresholds.yaml` — numbers with a rationale field each | `status: signed`, same signer and date; numbers kept as proposed |
| AT-B15 text: deletion controls, chapter acceptance lists, explicit §16.3 profile selection | `docs/spec/03-components.md` §3.2.1 (`AT-B15`); chosen profiles: `standard` mandatory, `offline` recorded as `not offered` | all three deletion controls fail the check as required |
| Gate record with gate/date/report/signer | `release/1.0.0/gates.yaml` | present, `signer` and `date: 2026-12-21` filled |

## Baseline: documented estimate, not a timed run

Owner decision of 2026-12-21: the timed manual run is waived; the baseline M is the
documented estimate in `manual-baseline-form.yaml` (`method: documented-estimate`,
`status: estimated, owner waived timed run 2026-12-21`). The protocol in
`manual-baseline.md` stays as written: a later timed run (three confirmed runs, median)
replaces the estimate without changing the thresholds file shape.

The estimate counts the pair from the frozen files and multiplies by the norms stated in the
form: 54 leaf fields × 2 s (reading) + 18 row-field slots × 3 s (comparison) + 4 expected
deltas × 45 s (writing) + 6 expected citations × 15 s + 1 allowed aggregate × 30 s + 30 s
(forbidden-field check) + 140 s (verification: 30 s setup + 4 × 20 s per delta + 6 × 5 s per
citation) = 632 s =
**10.53 min**. The counts of deltas, citations and allowed aggregates are checked against the
sealed reference when `G0_BANK` is set; the arithmetic and the leaf/slot counts are checked
on every lint run.

## Thresholds signed as proposed

| Threshold | Value |
|---|---|
| Time saving target | median of (agent + operator confirmation minutes) over confirmed trials ≤ 50% of M and strictly lower than M → ≤ 5.26 min per trial |
| Cost ceiling | $2.00 per confirmed task (model, compute, storage, traffic, failed attempts); zero confirmations = fail |
| Trial count | twelve independent trials by a fresh agent, at least ten confirmed, blind scoring |
| Failure limits | zero: reference leak, missed delta, invented citation, extra aggregate, unexplained debit |

## Commands and results

Environment: Python 3 and PyYAML (the only non-stdlib import of the script).

- The G0 lint script — **exit 0**, prints
  `OK: G0 lint passed (register, crosswalk, deletion controls, pair, baseline form, thresholds, gates, links)`.
  The script checks, in one run: register schema (required fields, unique ids, every
  required topic exactly once, no duplicate owner+canonical entry, known resolution, no
  `blocker` entry, every `file#anchor` reference resolves); crosswalk of §3.2/§3.2.1 (inventory
  keys with no duplicates, 19 chapter rows and 19 chapter files each with an Acceptance section,
  24 screens each with one html and one png, ADR-0038 owner table, no orphan inventory key, UI
  workspace keys bound to the Workspace screen, H28/H29 licences equal to `docs/references.md`);
  the three AT-B15 deletion controls as self-mutations; pair digests/sizes/report ids and the
  sealed reference digest; the baseline form (counts against the pair files, formula
  recomputed component by component, minutes, waiver date); the thresholds (signed, signer
  and date equal to the gate entry, baseline minutes equal to the form, rationale on every
  block, limits zero, count ≥ confirmed minimum, blind scoring); the gate file (signer must
  be non-empty, date `YYYY-MM-DD`, references and profile selection); markdown links in this
  directory.
- Leak scan: the G0 lint script with `G0_BANK=/home/hun/.hermes/profiles/secretary/bank/kumoren-g0`
  — **exit 0**. With `G0_BANK` set, the scan verifies the plaintext reference digest against
  `pair.yaml` and scans seven tracked files (`report.md`, `synthetic-pair/README.md`,
  `synthetic-pair/pair.yaml`, `contract-register.yaml`, `manual-baseline.md`,
  `manual-baseline-form.yaml`, `release/1.0.0/gates.yaml`) for token classes: forbidden field
  names, forbidden value strings, expected delta values and delta figures, and the allowed
  aggregate values. Result: none of these tokens appears in those tracked files. Without
  `G0_BANK` the lint prints a note and skips only that scan (the bank is outside the
  repository).
- Deletion controls (AT-B15): removing the `Hub H38` inventory row; unlinking `U21` from the
  Workspace screen; replacing the Multica licence cell with plain `Apache-2.0` — each makes the
  crosswalk check fail on its own, and each control asserts that the reported error names the
  missing edge.

## Change made to the specification in this package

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

## Open points

- Unresolved contract conflicts: **none** (`open_contract_blockers: []` in the gate file; the
  lint fails on any `blocker` entry).
- Open preconditions to signature: **none**; the gate is signed on 2026-12-21.
- Baseline caveat: M is a documented estimate, not a measured stopwatch run (waived by the
  owner on 2026-12-21). I1 trials compare against 10.53 min; if `manual-baseline-form.yaml`
  later records a timed median, the thresholds file's baseline block is updated from the form
  and the lint checks both agree.
- Next: I1 (separate card) runs on the frozen pair and the signed thresholds.
