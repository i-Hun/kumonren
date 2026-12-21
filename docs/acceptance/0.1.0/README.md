# I1 — first slice: Hub + Engine compare two Atlas reports

Acceptance evidence for step I1 of `docs/spec/16-acceptance-and-release.md` (§16.2.1).
One principal (`owner`), one agent, one model route (`byteplus/deepseek-v4-1-flash-economy-261214`
via BytePlus ModelArk; credential read from the `BYTEPLUS_API_KEY` environment variable, only the
variable name is in the repository), one read tool (`atlas.read`); the reference lives in a bank
outside this repository. The deterministic comparator remains as the fake transport
`fake/rule-compare-transport` for unit tests and as the test oracle; the 12 acceptance trials run
only on the real model route, with the model itself calling `atlas.read` through the Hub and real
usage cost taken from provider responses.

## Reproduce

```sh
./prototypes/hub-0.1/run.sh test            # format check, deps, build, PostgreSQL, 15 tests (fake transport)
./prototypes/hub-0.1/run.sh mutations       # guard_off, citation_off, reserve_after_send, leak_blind must FAIL
BYTEPLUS_API_KEY=<key> ./prototypes/hub-0.1/run.sh trials 12   # 12 fresh-agent trials on the real model
                                                # -> prototypes/hub-0.1/out/trials/t-01..t-12.json (untracked)
# local run: set -a; . ~/.hermes/profiles/secretary/.env; set +a; ./prototypes/hub-0.1/run.sh trials 12

G0_BANK=<bank dir> python3 scripts/i1_judge.py --self-test
G0_BANK=<bank dir> python3 scripts/i1_judge.py --trials prototypes/hub-0.1/out/trials --out docs/acceptance/0.1.0
```

`prototypes/hub-0.1/run.sh` pins the image by digest (`erlang:29.2-alpine`), Gleam 1.19.2 with sha256 per arch and
the PostgreSQL package versions, as `docs/STACK.md` and `prototypes/delegation-handoff/run.sh` do.

## What is in the slice

- `prototypes/hub-0.1/schema.sql` — recorded state; SQL is append-only.
- `prototypes/hub-0.1/src/hub.gleam`, `gateway.gleam`, `identity.gleam` — Hub mediates the two reports and the
  only allowed tool; the gateway refuses any other model route. `route.gleam` /
  `route_ffi.erl` run the real agent loop: up to 4 model requests, the model calls `atlas.read`
  for both reports through the Hub (tool messages), and accepts only a schema-conforming final
  JSON with exact citations, deltas and the required aggregate; usage and cost come from the
  provider response.
- `prototypes/hub-0.1/src/engine.gleam`, `citations.gleam`, `guard.gleam`, `leak.gleam` — Engine produces cited
  differences, a private draft and audit records; every citation is resolved back to the source
  report, leaked or forbidden material fails the answer.
- `prototypes/hub-0.1/src/db.gleam`, `prototypes/hub-0.1/src/*_ffi.erl` — short transactions around inference, never across it;
  reserves and ledger settle idempotently.
- `prototypes/hub-0.1/test/i1_test.gleam` — 15 tests on the fake transport and oracle: all expected deltas, real
  agent tool-call loop, no invented citation, no forbidden byte, no extra effect, every debit
  explained, planted-leak negative test, fresh agent per trial, fenced model JSON, multiline
  draft persistence, reservation bound covering actual prompt tokens plus output cap.

## Blind scoring

`scripts/i1_judge.py` reads the sealed bank out of band, scores `prototypes/hub-0.1/out/trials` against the
frozen pair and writes `report.md` / `trial-results.yaml` (counters, timings, cost only — no
reference values). The `real_model_route` gate rejects any trial whose evidence is not the real
HTTP transport, requested/actual model, or whose usage does not match the real provider response.

Leak probe: every sealed-answer token (all numeric values of expected deltas and the aggregate,
plus every forbidden value string) is searched with word boundaries in every file this slice adds
or changes relative to `origin/main`, including `docs/acceptance/0.1.0/`; only the two Atlas pair
reports (the product input) are excluded. A file is flagged on any float answer token, any
forbidden value string, or two or more distinct integer answer tokens in the same file; a lone
small integer such as the trial count collides with policy constants and is not flagged. No such
collision remains in the slice after naming the session TTL and the SQL probes away from answer
values. `--self-test` plants a float, a forbidden value, an integer pair and a lone integer and
checks each outcome, then requires a clean tree.

Time basis: a trial takes `agent_seconds` (measured wall time of the trial run) plus
`confirmation_seconds` (the out-of-band judge's confirmation check, machine time around scoring).
I1 has no human operator confirmation step — approvals arrive in I4 — so human operator minutes
are not measured and are reported as n/a, not as zero; the time gate is computed on the
machine-confirmed total.

Checks recorded for this report (`mutations.txt`, `report.md`): `./prototypes/hub-0.1/run.sh test` → 15 passed;
`./prototypes/hub-0.1/run.sh mutations` → guard_off, citation_off, reserve_after_send, leak_blind all FAILED;
`./prototypes/hub-0.1/run.sh trials 12` on the real BytePlus route → exactly 12 records written; judge → PASS,
12/12 confirmed, leak probe 0, real_model_route 0. The model cost is real (USD per trial in
`report.md`) and the sealed bank stays outside the repository.

Compute, storage and traffic are not metered in the local slice: `$0`; model cost only.

## Not in scope

I2–I6 (SSE/Stop/restarts, second user, approvals, concurrent agents), UI, installer, real data or
credentials, a second model route. `AGENTS.md` is unchanged.
