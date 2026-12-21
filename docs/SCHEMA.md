# Data schema — handoff slice

Status: canon for `prototypes/delegation-handoff/schema.sql`, 21 December 2026; **not** the
`kumoren-hub` schema, which is owned by
[§7.6.1](spec/07-team-agents-and-tasks.md#761-data-model),
[§11.7](spec/11-company-infrastructure.md#117-postgresql),
[§13.6.2](spec/13-operations-and-recovery.md#1362-hub-and-oban-in-one-database),
[ADR-0004](adr/0004-state-in-postgres.md), [ADR-0027](adr/0027-job-checkpoint-join-one-database.md),
[ADR-0038](adr/0038-module-contracts.md); see "Slice versus hub".

Writers: `prototypes/delegation-handoff/src/db_ffi.erl` (transitions, one transaction each),
`runtime_ffi.erl` (session bind/revoke), test fixtures (`reset/0`, `db_ffi.erl:173`). SQL is
**append-only**: no in-place rewrite of statements or constraints without a card saying so.

## 1. Tables

Line numbers: `db_ffi.erl` unless noted.

| Table (`schema.sql`) | Key and constraints | Holds | Written by |
|---|---|---|---|
| `agents`:1 | PK `agent_id`; `kind IN ('personal','team')` | Agent records: `team_id`/`owner` | Seed rows only (`schema.sql:7–11`/`reset/0`) |
| `bindings`:13 | PK `(user_id,agent_id,family)`; `family IN ('personal','team','review')` | Only triples `bind` may sign | Seed rows only |
| `runtime_secret`:27 | PK `secret_id`; `secret` | HMAC key made at start, never in code | `ensure_secret/0`:228 |
| `sessions`:32 | PK `session_id`; FK `(user_id,agent_id,family)` → `bindings`; `signature`/`expires_at`/`revoked_at` | Sessions; revocation is a timestamp, no deletes | `runtime_ffi.erl:28–33` (`create_session`/`set_session_signature`), `revoke_session/1`:1216 |
| `slots`:45 | PK `agent_id` → `agents`; `active_call_id`/`version` | WIP slot (WIP=1) per agent, CAS version | `admit_inserts`:441/`insert_outcome`:759/`cancel_call`:1243/`recover_orphan_row`:1371 |
| `cards`:52 | PK `card_id`; FK `agent_id`; `call_id UNIQUE`; `state`/`version`/`review_revision`/`reviewer`/`current_run_id`/`result_revision`/`evidence_digest` | Planner card, review state of a call | `ensure_card`:495/`admit_inserts`:441/`insert_outcome`:759/`change_reviewer`:1030/`resubmit`:1068/`accept_review`:1133/`cancel_call`:1243 |
| `blockers`:69 | PK `(card_id,blocker_card_id)`, both FK `cards` | Checked at admission; `done` blockers don't block | Test fixtures / `create_card/5`:610 |
| `calls`:75 | PK `call_id`; `chain_id`/`caller_agent`/`target_agent`/`principal`/`state`/`run_id`/`card_id`/`result_revision`/`caller_session`/`ack`/`created_at` | One synchronous delegation call | as `slots` |
| `runs`:91 | PK `run_id`; FK `card_id`; `call_id UNIQUE` FK `calls`; `UNIQUE(card_id,intent_id)` | One card execution per call: `payer`/`model`/`maximum`/`state` | as `slots` |
| `reservations`:105 | PK `reservation_id`; `run_id UNIQUE` FK `runs`; `payer`/`model`/`maximum`/`state` | Budget reservation for one run | as `slots` |
| `queue`:114 | PK `queue_id`; `run_id UNIQUE` FK `runs`; `position bigserial` | Target agent's admission queue entry | as `slots` |
| `planner_steps`:122 | PK `(card_id,idx)`; FK `card_id`; `op`/`output`/`executed_at` | Private steps, only for the card's `planner_owner` | `prepare_steps/4`:633/`execute_steps/4`:660 |
| `results`:131 | PK `call_id` FK `calls`; `card_id`/`run_id`/`revision`/`digest`/`payload` | Immutable outcome of a call | `insert_outcome`:759 |
| `inbox`:141 | PK `inbox_id`; FK `call_id`; `UNIQUE(call_id,agent_id)`; `delivered_at` null until ack | One delivery per call to its caller | `insert_outcome`:759/`receive_delivery`:1174 |
| `charges`:152 | PK `charge_id`; `call_id UNIQUE` FK `calls`; `run_id`/`amount` | Exactly one charge per call | `insert_outcome`:759 |
| `reviews`:160 | PK `review_id`; FK `card_id`; `run_id`/`result_revision`/`digest`/`reviewer`/`state`/`revision` | Review requests over result revisions | `insert_outcome`:759/`change_reviewer`:1030/`resubmit`:1068/`accept_review`:1133 |
| `task_events`:171 | PK `seq bigserial`; FK `card_id`; `audience IN ('shared','planner')`; `payload` | Append-only log; `planner` events only for `planner_owner` | `record_event/5`:111/`record_shared/4`:117 |

States: `cards` `todo`/`in_progress`/`in_review`/`done`; `calls` `running`/`committed`/
`cancelled`/`rolled_back`; `runs` `running`/`succeeded`/`cancelled`/`rolled_back`;
`reservations` `held`/`settled`/`released`; `queue` `queued`/`done`/`cancelled`; `reviews`
`requested`/`accepted`/`superseded`.

## 2. Allowed transitions

One transaction per row, `SELECT … FOR UPDATE` on affected rows.

| Transition | Function | Writes |
|---|---|---|
| Admit a call | `admit_call_session/10`:323 → `admit_inserts`:441 | Insert `calls`/`runs` `running`, `reservations` `held`, `queue` `queued`; set `slots.active_call_id`, bump `slots.version`; set `cards.current_run_id`, `cards.state='in_progress'`, bump `cards.version` |
| Refuse admission | same | `busy`/`blocked`/`denied` return before writes (no `inbox`/`charges`/`runs` row) |
| Commit a result | `commit_call/5`:729 → `insert_outcome`:759 | Insert `results`, `inbox` (`delivered_at` NULL), `charges`; `calls.state='committed'`, `ack=false`, `result_revision=1`; `runs.state='succeeded'`; `reservations.state='settled'`; `queue.state='done'`; release slot (`active_call_id=NULL`, version+1); card → `done` without `reviewer`, else `in_review` + `reviews` row `requested` |
| Commit retry | `commit_call/5`:729 | Same digest → existing result; other digest → `conflict` |
| Change reviewer | `change_reviewer/4`:1030 | Pending `reviews` → `superseded`; card → `in_progress`, bump `review_revision`/`version`; old reviewer loses access ([§7.6.2 rule 1](spec/07-team-agents-and-tasks.md#762-rules)) |
| Resubmit same evidence | `resubmit/4`:1068 | New `reviews` row `requested` at current revision; no new run or charge ([§7.7](spec/07-team-agents-and-tasks.md#77-return-for-rework)) |
| Accept review | `accept_review/3`:1133 | `reviews.state='accepted'`; card → `done` |
| Deliver to caller | `receive_delivery/4`:1174 | Sets `inbox.delivered_at=now()`, `calls.ack=true` only while `delivered_at IS NULL`; repeat refused |
| Stop a session | `stop_call/1`:1227 → `cancel_call`:1243 | `calls`/`runs`/`queue` → `cancelled`, `reservations` → `released`, slot released, card → `todo`, `current_run_id=NULL`, `call.cancelled` event |
| Recover after restart | `recover_orphans/0`:1350 | Uncommitted run: `runs`/`calls` → `rolled_back`, `reservations` → `released`, `queue` → `cancelled`, slot released, card → `todo`; revoked caller session → `cancel_call` semantics (`cancelled`) |
| Revoke a session | `revoke_session/1`:1216 | Sets `sessions.revoked_at`; later binds/asks/commits refused |

## 3. Invariants

1. **WIP = 1 per agent.** Only admission sets `slots.active_call_id`; commit, cancel, recovery
   clear it; the competing admitter gets `Busy`.
2. **One outcome per call.** Keys above: a retry adds no second result, delivery or charge.
3. **Exactly-once delivery.** `inbox.delivered_at` set only when null (`db_ffi.erl:1174`);
   `calls.ack` mirrors it.
4. **A refusal writes nothing.** Authorization (`runtime_ffi.erl:57–81`, `exchange_ffi.erl:146`),
   slot, blocker, version checks precede inserts.
5. **Principals come from sessions.** `calls.principal`, `runs.principal`, `cards.principal`, never
   request fields.
6. **Secrets are generated, not seeded** (`ensure_secret/0` at start).
7. **History is append-only.** Only `state`/timestamps change; `results`, `charges`, `reviews`
   (row per revision), `task_events` are never edited away.
8. **Private Planner state stays private.** `planner_steps`, `audience='planner'` events: only
   the card's `planner_owner` (`exchange.gleam:49`, `:111–149`).

Sources for 4–8 and refusals: [README](../prototypes/delegation-handoff/README.md).

## 4. Slice versus hub

| Slice table | Grows into (spec) |
|---|---|
| `agents` | Agent record of [§7.2.1](spec/07-team-agents-and-tasks.md#721-agent-record) (owner, accountable admin, kind personal/team/service) |
| `cards` | `tasks` (§7.6.1) plus private Planner cards ([ADR-0024](adr/0024-private-team-agent-state-single-steward.md)); hub statuses `backlog`/`todo`/`in_progress`/`blocked`/`in_review`/`done`/`cancelled` |
| `blockers` | `task_relations` (`blocks`, `relates`) and blocked rules (§7.6.2) |
| `calls` | Delegation calls and chain audit of [§7.4](spec/07-team-agents-and-tasks.md#74-synchronous-delegation-closes-b02), [§7.5](spec/07-team-agents-and-tasks.md#75-audit-of-delegation-chains); §7.6.1 lists no `calls` table |
| `runs` | `task_runs` (§7.6.1, [§7.6.4](spec/07-team-agents-and-tasks.md#764-runs)) with turn/job/operation keys, cost, actual model |
| `reviews` | `task_reviews` (`requested`/`accepted`/`returned`/`superseded`) and rework rules (§7.7) |
| `task_events` | `task_events` (§7.6.1), append-only |
| `sessions`, `runtime_secret`, `bindings` | Hub identity/session store in schema `hub`, RLS by owner (§11.7, ADR-0004) |
| `results`, `inbox`, `charges`, `reservations`, `queue`, `planner_steps` | Slice forms of commit/outbox/delivery, reservation, settlement ([§10.7](spec/10-models-and-compute.md#107-reservation-and-settlement)), private Planner state (ADR-0024) |

Absent: `boards`, `task_triggers`, `task_relations`; the `oban` schema; Hindsight's
separate database. The hub layout (`hub` + `oban` schemas in one database, Elixir-owned
`Ecto.Multi`, RLS, migration job; §11.7, §13.6.2, ADR-0038) is not implemented.
