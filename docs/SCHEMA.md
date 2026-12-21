# Data schema — handoff slice

Canon for `prototypes/delegation-handoff/schema.sql` (21 December 2026), **not** `kumoren-hub`
(owners: [§7.6.1](spec/07-team-agents-and-tasks.md#761-data-model),
[§11.7](spec/11-company-infrastructure.md#117-postgresql),
[§13.6.2](spec/13-operations-and-recovery.md#1362-hub-and-oban-in-one-database),
[ADR-0004](adr/0004-state-in-postgres.md), [ADR-0027](adr/0027-job-checkpoint-join-one-database.md),
[ADR-0038](adr/0038-module-contracts.md); §4). Writers: `prototypes/delegation-handoff/src/db_ffi.erl`
(transitions), `runtime_ffi.erl` (sessions), fixtures (`reset/0`, `db_ffi.erl:173`).
SQL is **append-only**: no in-place rewrite without a card.

## 1. Tables

`table`:line keys: holds; writers (`db_ffi.erl` lines). "Core" =
`admit_inserts`:441/`insert_outcome`:759/`cancel_call`:1243/`recover_orphan_row`:1371.

- `agents`:1 PK `agent_id`, `kind IN ('personal','team')`, `team_id`/`owner`; seed (`schema.sql:7–11`/`reset/0`).
- `bindings`:13 PK `(user_id,agent_id,family)`, `family IN ('personal','team','review')`: triples `bind` may sign; seed only.
- `runtime_secret`:27 PK `secret_id`, `secret`: HMAC key made at start (`ensure_secret/0`:228).
- `sessions`:32 PK `session_id`, FK `(user_id,agent_id,family)` → `bindings`, `signature`/`expires_at`/`revoked_at`: revocation is a timestamp, no deletes; `runtime_ffi.erl:28–33` (`create_session`/`set_session_signature`), `revoke_session/1`:1216.
- `slots`:45 PK `agent_id` → `agents`, `active_call_id`/`version`: WIP=1 per agent, CAS version; core.
- `cards`:52 PK `card_id`, FK `agent_id`, `call_id UNIQUE`, `state`/`version`/`review_revision`/`reviewer`/`current_run_id`/`result_revision`/`evidence_digest`: Planner card, review state; `ensure_card`:495/`admit_inserts`/`insert_outcome`/`change_reviewer`:1030/`resubmit`:1068/`accept_review`:1133/`cancel_call`.
- `blockers`:69 PK `(card_id,blocker_card_id)` FK `cards`: checked at admission, `done` ones don't block; fixtures/`create_card/5`:610.
- `calls`:75 PK `call_id`, `chain_id`/`caller_agent`/`target_agent`/`principal`/`state`/`run_id`/`card_id`/`result_revision`/`caller_session`/`ack`/`created_at`: one delegation call; core.
- `runs`:91 PK `run_id`, FK `card_id`, `call_id UNIQUE` FK `calls`, `UNIQUE(card_id,intent_id)`, `payer`/`model`/`maximum`/`state`: one card execution per call; core.
- `reservations`:105 PK `reservation_id`, `run_id UNIQUE` FK `runs`, `payer`/`model`/`maximum`/`state`: run budget; core.
- `queue`:114 PK `queue_id`, `run_id UNIQUE` FK `runs`, `position bigserial`: admission queue; core.
- `planner_steps`:122 PK `(card_id,idx)`, `op`/`output`/`executed_at`: private steps (`planner_owner` only); `prepare_steps/4`:633/`execute_steps/4`:660.
- `results`:131 PK `call_id` FK `calls`, `card_id`/`run_id`/`revision`/`digest`/`payload`: immutable; `insert_outcome`.
- `inbox`:141 PK `inbox_id`, FK `call_id`, `UNIQUE(call_id,agent_id)`, `delivered_at` null until ack: one delivery per call; `insert_outcome`/`receive_delivery`:1174.
- `charges`:152 PK `charge_id`, `call_id UNIQUE` FK `calls`, `run_id`/`amount`; `insert_outcome`.
- `reviews`:160 PK `review_id`, `card_id`, `run_id`/`result_revision`/`digest`/`reviewer`/`state`/`revision`: one per result revision; `insert_outcome`/`change_reviewer`/`resubmit`/`accept_review`.
- `task_events`:171 PK `seq bigserial`, FK `card_id`, `audience IN ('shared','planner')`, `payload`: append-only log; `record_event/5`:111/`record_shared/4`:117.

States: `cards` `todo`/`in_progress`/`in_review`/`done`; `calls` `running`/`committed`/`cancelled`/`rolled_back`;
`runs` `running`/`succeeded`/`cancelled`/`rolled_back`; `reservations` `held`/`settled`/`released`;
`queue` `queued`/`done`/`cancelled`; `reviews` `requested`/`accepted`/`superseded`.

## 2. Allowed transitions

Each: one transaction, `SELECT … FOR UPDATE` on affected rows.

- **Admit:** `admit_call_session/10`:323 → `admit_inserts`: insert `calls`/`runs` `running`, `reservations` `held`, `queue` `queued`; set `slots.active_call_id`, `cards.current_run_id`, `cards.state='in_progress'`; bump `slots.version`, `cards.version`.
- **Refuse admission:** `busy`/`blocked`/`denied`; authorization (`runtime_ffi.erl:57–81`, `exchange_ffi.erl:146`), slot, blocker, version checks precede any write.
- **Commit:** `commit_call/5`:729 → `insert_outcome`: insert `results`, `inbox` (`delivered_at` NULL), `charges`; `calls.state='committed'`, `ack=false`, `result_revision=1`; `runs.state='succeeded'`; `reservations.state='settled'`; `queue.state='done'`; release slot (`active_call_id=NULL`, version+1); card → `done`, or with `reviewer` `in_review` + `reviews` `requested`.
- **Commit retry:** same digest → existing result, else `conflict`.
- **Change reviewer:** `change_reviewer/4`: pending `reviews` → `superseded`; card → `in_progress`, bump `review_revision`/`version`; old reviewer loses access ([§7.6.2 rule 1](spec/07-team-agents-and-tasks.md#762-rules)).
- **Resubmit same evidence:** `resubmit/4`: new `reviews` `requested`, no new run or charge ([§7.7](spec/07-team-agents-and-tasks.md#77-return-for-rework)).
- **Accept review:** `accept_review/3`: `reviews.state='accepted'`, card → `done`.
- **Deliver:** `receive_delivery/4`: `inbox.delivered_at=now()`, `calls.ack=true` only while `delivered_at IS NULL`; repeat refused.
- **Stop session:** `stop_call/1`:1227 → `cancel_call`: `calls`/`runs`/`queue` → `cancelled`, `reservations` → `released`, slot freed, card → `todo`, `current_run_id=NULL`, event `call.cancelled`.
- **Recover:** `recover_orphans/0`:1350: uncommitted run → `runs`/`calls` `rolled_back`, `reservations` `released`, `queue` `cancelled`, slot freed, card `todo`; revoked caller session → `cancel_call`.
- **Revoke session:** `revoke_session/1` sets `sessions.revoked_at`; later binds, asks, commits refused.

## 3. Invariants

1. WIP = 1 per agent: only admission sets `slots.active_call_id`; a competitor gets `Busy`.
2. One result, delivery, charge per call, retries included (`db_ffi.erl:1174`; `calls.ack` mirrors `delivered_at`).
3. `calls.principal`/`runs.principal`/`cards.principal` come from sessions, never request fields; secrets generated, never in code or seeds.
4. Append-only: only `state`/timestamps change; `results`, `charges`, `reviews`, `task_events` never edited away.
5. `audience='planner'` events and steps: `planner_owner` only (`exchange.gleam:49`, `:111–149`).

## 4. Slice versus hub

`agents` → agent record ([§7.2.1](spec/07-team-agents-and-tasks.md#721-agent-record)); `cards` → `tasks` + private Planner cards
([ADR-0024](adr/0024-private-team-agent-state-single-steward.md); adds `backlog`/`blocked`/`cancelled`); `blockers` → `task_relations`
(`blocks`, `relates`); `calls` → delegation calls ([§7.4](spec/07-team-agents-and-tasks.md#74-synchronous-delegation-closes-b02),
[§7.5](spec/07-team-agents-and-tasks.md#75-audit-of-delegation-chains)); `runs` → `task_runs` ([§7.6.4](spec/07-team-agents-and-tasks.md#764-runs));
`reviews` → `task_reviews` (adds `returned`); identity tables → schema `hub`, RLS; rest → outbox, settlement
([§10.7](spec/10-models-and-compute.md#107-reservation-and-settlement)), Planner state.

Not implemented: `boards`, `task_triggers`, `task_relations`, Hindsight's database, `hub` + `oban`
schemas in one database, Elixir-owned `Ecto.Multi`, RLS, migration job.
