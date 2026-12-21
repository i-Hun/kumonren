# I2 verification report

Step I2 of `docs/spec/16-acceptance-and-release.md` §16.2.1: interrupt SSE, Stop, kill Engine,
change leader and retry by cursor; distinguish cancellation from a lost reply; one committed
answer on success, no duplicate approval, one settlement per attempt or full hold (§10).
Model route, principal, agent and read tool unchanged from I1
(`byteplus/deepseek-v4-1-flash-economy-261214`, `owner`, `atlas-comparer`, `atlas.read`).

## Checks

| check | result | evidence |
|---|---|---|
| tests (fake transport) | PASS — 21 passed, no failures | `./prototypes/hub-0.2/run.sh test` (format check, build, PostgreSQL, 15 adapted I1 + 6 new) |
| mutations | PASS — 7/7 FAILED (caught) | `./prototypes/hub-0.2/run.sh mutations`: guard_off, citation_off, reserve_after_send, leak_blind, cancel_as_lost, cursor_off_by_one, kill_release |
| SSE replay by cursor | PASS | `happy_stream_test`: seq = 1..N, `gaps == []`, re-read identical, every cursor returns exactly the tail, no effect re-execution |
| Stop vs lost reply | PASS | `cancel_before_first_request_test` / `cancel_mid_run_test` → `cancelled`; `sse_break_lost_reply_test`, `kill_engine_lost_test` → `interrupted` |
| one settlement per attempt or full hold | PASS | cancel: observed usage per completed attempt; kill: open reservation → `expired`, provisional, full hold maximum; `reconcile() == []` in all scenarios |
| no duplicate approval on reconnect | PASS | stream replay is a read of durable rows; `tool_calls` count unchanged after repeated reads (approvals arrive in I4) |
| real-route regression | PASS | `./prototypes/hub-0.2/run.sh trials 2` → t-01, t-02 both `done`, 4 deltas / 6 citations / 1 aggregate, usage final, `reconcile: []`; cost 3254 and 3008 micro-dollars |

## Gates

- `interrupt_matrix`: PASS — every §10.7.4 outcome in `docs/acceptance/0.2.0/README.md` is asserted by a test.
- `freeze_on_uncertainty`: PASS — `kill_release` (releasing a lost hold instead of settling it) is caught red.
- `real_model_route`: PASS — acceptance trials ran on the real HTTP transport; fake transport confined to tests.

**Verdict: PASS**

Known limitation (documented in README): `turn_events` seq assignment assumes the single delivery
loop per trial; concurrent writers to one stream are not exercised in this slice. No automatic
recovery turn exists — no checkpoints, per §4.6 missing checkpoint means no automatic recovery.
