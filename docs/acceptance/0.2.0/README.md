# I2 — прерывания: SSE-курсор, Stop, kill Engine, смена лидера

Acceptance evidence for step I2 of `docs/spec/16-acceptance-and-release.md` (§16.2.1).
Builds directly on the I1 slice (`prototypes/hub-0.1/`, untouched): same principal (`owner`), same agent
(`atlas-comparer`), same model route (`byteplus/deepseek-v4-1-flash-economy-261214` via BytePlus
ModelArk, credential read from `BYTEPLUS_API_KEY` — only the variable name is in the repository),
same single read tool (`atlas.read`). New in this slice: a durable per-turn event stream with a
cursor, user Stop, Engine death and hub-leader change, each with a distinct terminal state and a
distinct money outcome per §10.7.4.

## Reproduce

```sh
./prototypes/hub-0.2/run.sh test            # format check, deps, build, PostgreSQL, 21 tests (fake transport)
./prototypes/hub-0.2/run.sh mutations       # 7 mutations, each must FAIL (be caught by a test)
BYTEPLUS_API_KEY=<key> ./prototypes/hub-0.2/run.sh trials 2   # real-route happy-path regression
# local run: set -a; . ~/.hermes/profiles/secretary/.env; set +a; ./prototypes/hub-0.2/run.sh trials 2
```

`prototypes/hub-0.2/run.sh` pins the image by digest (`erlang:29.2-alpine`), Gleam 1.19.2 and PostgreSQL versions,
as `prototypes/hub-0.1/run.sh` does.

## What is in the slice

- `prototypes/hub-0.2/schema.sql` — recorded state; SQL is append-only. New: `turn_events` (durable per-turn event
  stream, `(trial_id, seq)` unique, seq starts at 1 with no gaps, append-only trigger),
  `cancellations` (Stop requests), `hub_state` (leader epoch); `trials`/`turns`/`usage` carry the
  new terminal states and the `expired` usage status.
- **SSE with a cursor.** Every state change of a turn is appended to `turn_events` in the same
  transaction as the state it describes (`turn.started`, `tool_call.started/finished`, `usage`,
  `token`, `draft.saved`, `final`, `error`). The final answer text is delivered as `token` events
  (24-grapheme chunks). A client reads via `prototypes/hub-0.2/src/stream.gleam`: `read(trial, cursor)` returns the
  durable suffix after the cursor, `acked` is the durable cursor, `gaps` checks seq contiguity.
  Reconnecting after a break replays from the cursor without duplicates or gaps; an interrupted
  prefix has no `final` and is not an answer.
- **Stop.** `db.request_cancel` records the Stop; the Engine checks it at the next step boundary,
  starts no new external action, and finishes the trial as `cancelled` (`prototypes/hub-0.2/src/engine.gleam`,
  `Outcome::Cancelled`). Money: every completed attempt was already settled `completed` against
  observed usage; nothing else is charged — one settlement per attempt (§10.7.4).
- **Lost reply — SSE break.** Fault `sse_break`: delivery stops after the first token event; the
  turn is `interrupted` with failure `stream_broken`, no answer, no automatic retry. Money: the
  provider completed before the break, so both attempts settle `completed` at observed usage.
- **Lost reply — kill Engine.** Fault `hang_request` freezes a model request; the test kills the
  Engine process mid-turn. `prototypes/hub-0.2/src/reaper.gleam` (`sweep()`) is the hub reaper: a running turn whose
  Engine owner process is dead becomes `lost`, recorded as trial `interrupted`/`engine_lost`. The
  open reservation settles `expired`, provisional, at the full hold maximum — unknown billing
  consumes the maximum, one settlement per attempt or full hold (§10.7.4).
- **Leader change.** `turns.epoch` is stamped at admission from `hub_state`. After `db.epoch_bump`
  the reaper marks running turns of the older epoch `lost` → `interrupted`/`stale_epoch`; turns
  admitted in the new epoch are untouched. No automatic recovery turn exists in this slice: there
  are no checkpoints, and per §4.6 a missing checkpoint means no automatic recovery — the durable
  stream prefix stays readable by cursor.
- **No duplicate approval.** There are no approvals in I2 (they arrive in I4); the replay is a
  read of durable rows and never re-executes tool calls — asserted by the reconnect test
  (`tool_calls` count unchanged after repeated reads).
- **On duplicate, gap or released uncertainty → freeze.** `stream.gaps` reports any seq break;
  mutation `kill_release` (reaper releases the hold instead of settling it) is caught red by the
  kill test, so a released-uncertainty shortcut cannot land silently.
- `prototypes/hub-0.2/src/i2_ffi.erl` — 6-line test helper (spawn unlinked / kill) for the kill scenario.

## Money outcomes by interruption (§10.7.4)

| Scenario | Trial state | Usage rows | Settled |
|---|---|---|---|
| Happy path | `done` | per attempt `completed`, final | observed usage, refunds cover the rest |
| Stop before first request | `cancelled` | none | 0 |
| Stop after k requests | `cancelled` | k × `completed` | observed usage per attempt |
| SSE break mid-answer | `interrupted` (`stream_broken`) | all `completed` | observed usage (provider finished before the delivery break) |
| Engine killed mid-request | `interrupted` (`engine_lost`) | open → `expired`, provisional | full hold maximum |
| Old-epoch turn after failover | `interrupted` (`stale_epoch`) | open → `expired` (if any) | full hold maximum |

Reconcile (`budget_counters` vs ledger vs usage vs holds) is empty in every scenario; `reconcile()`
returns drifts if a settlement, refund or hold state disagrees.

## Verification recorded

- `./prototypes/hub-0.2/run.sh test` → 21 passed, no failures (15 I1 tests adapted + 6 new: happy stream and
  cursor-replay integrity, SSE break, Stop before first request, Stop mid-run, kill Engine,
  stale epoch).
- `./prototypes/hub-0.2/run.sh mutations` → guard_off, citation_off, reserve_after_send, leak_blind, cancel_as_lost,
  cursor_off_by_one, kill_release — all FAILED (each mutation is caught by at least one test).
- `./prototypes/hub-0.2/run.sh trials 2` on the real BytePlus route → t-01, t-02 both `done`, 4 deltas, 6 citations,
  1 aggregate, both usage rows `completed`/final, `reconcile: []`; costs 3254 and 3008 micro-dollars.

## Not in scope

Approvals (I4), a second user (I3), UI/SSE HTTP endpoint and browser (the durable stream and cursor
semantics are the slice; the wire transport arrives with the web UI), checkpoints and automatic
recovery turns, a second model route, `AGENTS.md` changes. `prototypes/hub-0.1/` is untouched.

Known limitation, documented: `turn_events` seq assignment relies on the single delivery loop per
trial (the slice has one Engine per turn); concurrent writers to one trial stream are not exercised.
