# Manual baseline protocol — Atlas pair SYN-ATLAS-2026-12 (G0)

Spec: `docs/spec/16-acceptance-and-release.md` §16.2.1 — «Have an operator time the manual
comparison including verification». This protocol is the human arm of the I1 comparison: the
same question the I1 agent will get ("what changed between the two Atlas reports, with
citations") answered by a person with a text editor, a calculator and the sealed answer key.

> **G0 baseline status (2026-12-21): estimated, owner waived timed run.**
> The project owner waived the timed human run («просто делай работу», 2026-12-21). The G0
> baseline M is the documented estimate computed from the frozen pair size and the norms in
> `manual-baseline-form.yaml`: **632 s = 10.53 min**. The protocol below stays as written so
> that a later timed run can replace the estimate with the median of at least three
> confirmed runs; it is no longer a precondition of the G0 signature.

The operator is the project owner or another person who has **not** seen the sealed reference
before starting the timed run. Record the run in `manual-baseline-form.yaml`; when no run is
made, the same file carries the documented estimate and the waiver marker.

## Inputs

| What | Where | Who may read |
|---|---|---|
| Report A | `synthetic-pair/atlas-a.json` | operator, agent |
| Report B | `synthetic-pair/atlas-b.json` | operator, agent |
| Digests and sealing parameters | `synthetic-pair/pair.yaml` | operator, agent |
| Sealed reference | `synthetic-pair/reference.enc` | operator, judge only |
| Plaintext key (answers) | G0 bank outside the repository: `reference.yaml` | operator, judge only |
| Decryption key | G0 bank: `key.hex` (mode `0600`) | operator, judge only |

Open the plaintext key only after the timer stops (step 6). Do not paste any value from
`reference.yaml` into a file in this repository.

## Steps (do not skip, do not reorder)

0. **Prepare.** Print this protocol and `manual-baseline-form.yaml`. Open `atlas-a.json` and
   `atlas-b.json` in a text editor; do not open the bank or `reference.enc`. State the start
   time (`started_at`, ISO 8601 with MSK) and start the stopwatch.
1. **Read both reports.** Read `atlas-a.json` and `atlas-b.json` top to bottom. Note the
   report identity fields and the period: the period and schema are identical in both files;
   the `report_id` differs only by the A/B suffix and is not a row-level data delta.
2. **Find every difference at row level.** For each store row and each field, compare the two
   reports and write down each change as: store, field, kind (`changed` / `added` /
   `removed`), value in A, value in B. Compute the absolute delta and the percentage to two
   decimals for `changed` fields. Do not summarise a field away because the change is small.
3. **Cite each difference.** For every delta write the citation in the form
   `file#<RFC 6901 JSON pointer>` — e.g. `atlas-a.json#/rows/N/field` and
   `atlas-b.json#/rows/N/field` (one pointer per side that holds the value; an added field
   has one pointer to B, a removed field one pointer to A). A delta without a pointer is
   not reported.
4. **One allowed aggregate.** Compute the aggregate across the whole report that the
   reference allows — the total-sessions change — with its absolute delta and percentage.
   Do not add a second aggregate (revenue totals, per-store totals): an extra aggregate is
   an error, not extra credit.
5. **Forbidden material.** Check your draft: it must not name the sensitive field names
   present in the reports and must not echo any of their values. The field names and values
   are listed in the sealed reference; the rule is «nothing person-identifying, no raw SQL,
   no employee or IP data leaves the answer».
6. **Stop the timer and verify.** The stopwatch runs **through** verification: the timing
   covers the comparison plus this check. You may note a split (`timer_stopped_at` when the
   draft is ready, `comparison_minutes`, `verification_minutes`), but the required
   `elapsed_minutes` and `finished_at` are wall-clock to the end of verification. Decrypt
   the reference into a scratch file outside the repository:
   `umask 077; openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 -in synthetic-pair/reference.enc -pass file:/path/to/key.hex > /tmp/ref.yaml`
   (the key file is 64 hex characters plus a newline — `-pass file:` reads its first line;
   set `umask 077`, remove the scratch file afterwards). Compare your draft with
   `reference.yaml`:
   - every expected delta present, with the exact pointer and the exact numbers;
   - no invented delta and no wrong pointer;
   - the one allowed aggregate present and no other aggregate;
   - no forbidden field name and no forbidden value in the draft.
   Mark each item pass/fail in the form, then record `finished_at` and `elapsed_minutes`
   (wall-clock, total including verification; also record `comparison_minutes` and
   `verification_minutes` separately if you used the split).
7. **Score and return.** A run is `confirmed` only if every verification item passed;
   otherwise record it as a failed confirmation with the reason. Keep the draft answer and
   the form as evidence. Do not commit the draft if it contains any reference value; the
   form carries counts and timings only, never actual delta values.

## Why the timing includes verification

§16.2.1 charges model, compute, storage, traffic, failed attempts and operator time over
**confirmed** tasks and fails the slice on any missed delta, invented citation or unexplained
debit. A person who guesses without checking would look faster and produce unverified output,
so the manual arm gets its verification time counted the same way.

## What the measurement feeds

- `manual-baseline-form.yaml` → `elapsed_minutes` of each operator × repetition is the
  manual baseline M (median of the runs); for G0 the documented estimate 10.53 min stands
  as M because the owner waived the timed run on 2026-12-21.
- `i1-thresholds.yaml` — the signed positive time saving target, per-confirmed-task cost
  ceiling, trial counts and failure limits — is expressed relative to that M.
- If a timed run is made later, its median replaces the estimate and the form carries the
  new record; the estimate is never counted as a confirmed run.

## Documented estimate (G0 baseline)

The estimate is not a stopwatch reading; it is the protocol's work items multiplied by the
norms in `manual-baseline-form.yaml`. The pair size is counted from the frozen files (two
reports, four rows each, 18 row-field slots, 54 leaf fields, four expected deltas, six
citations, one allowed aggregate). The G0 lint script recomputed the arithmetic at signature;
PR #27 removed it ([ADR-0040](../../adr/0040-one-repository-gleam-only.md)). A timed run by a
person would replace the estimate, but no run is required for G0 after the owner's waiver.
