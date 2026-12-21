# I1 — first slice: Hub + Engine compare two Atlas reports

Acceptance evidence for step I1 of `docs/spec/16-acceptance-and-release.md` (§16.2.1).
One principal (`owner`), one agent, one model route (`local/rule-compare-v1`), one read tool
(`read_report`); the reference lives in a bank outside this repository.

## Reproduce

```sh
./i1/run.sh test            # format check, deps, build, PostgreSQL, 12 tests
./i1/run.sh mutations       # guard_off, citation_off, reserve_after_send, leak_blind must FAIL
./i1/run.sh trials 12       # 12 fresh-agent trials -> i1/out/trials/t-01..t-12.json (untracked)

G0_BANK=<bank dir> python3 scripts/i1_judge.py --self-test
G0_BANK=<bank dir> python3 scripts/i1_judge.py --trials i1/out/trials --out docs/acceptance/i1
```

`i1/run.sh` pins the image by digest (`erlang:29.2-alpine`), Gleam 1.19.2 with sha256 per arch and
the PostgreSQL package versions, as `docs/STACK.md` and `handoff/run.sh` do.

## What is in the slice

- `i1/schema.sql` — recorded state; SQL is append-only.
- `i1/src/hub.gleam`, `gateway.gleam`, `identity.gleam` — Hub mediates the two reports and the
  only allowed tool; the gateway refuses any other model route.
- `i1/src/engine.gleam`, `citations.gleam`, `guard.gleam`, `leak.gleam`, `route.gleam` — Engine
  produces cited differences, a private draft and audit records; every citation is resolved back
  to the source report, leaked or forbidden material fails the answer.
- `i1/src/db.gleam`, `i1/src/*_ffi.erl` — short transactions around inference, never across it;
  reserves and ledger settle idempotently.
- `i1/test/i1_test.gleam` — 12 tests: all expected deltas, no invented citation, no forbidden
  byte, no extra effect, every debit explained, planted-leak negative test, fresh agent per trial.

## Blind scoring

`scripts/i1_judge.py` reads the sealed bank out of band, scores `i1/out/trials` against the
frozen pair and writes `report.md` / `trial-results.yaml` (counters, timings, cost only — no
reference values). Its leak probe searches the numeric answer tokens (expected deltas, aggregate)
with word boundaries in the files this slice adds or changes relative to `origin/main`, and
`--self-test` plants one token to prove the probe fires.

Compute, storage and traffic are not metered in the local slice: `$0`; model cost only.

## Not in scope

I2–I6 (SSE/Stop/restarts, second user, approvals, concurrent agents), UI, installer, real data or
credentials, a second model route. `AGENTS.md` is unchanged.
