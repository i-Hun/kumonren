# Data schema — handoff slice

Status: canon for `prototypes/delegation-handoff/schema.sql` as of 21 December 2026.
Scope: **this is the schema of the synthetic slice, not the hub schema.** The product's
data model is owned by the specification — [§7.6.1](spec/07-team-agents-and-tasks.md#761-data-model),
[§11.7](spec/11-company-infrastructure.md#117-postgresql),
[§13.6.2](spec/13-operations-and-recovery.md#1362-hub-and-oban-in-one-database) — and by
[ADR-0004](adr/0004-state-in-postgres.md), [ADR-0027](adr/0027-job-checkpoint-join-one-database.md),
[ADR-0038](adr/0038-module-contracts.md). Where this slice simplifies a hub table, the
"Slice versus hub" section says so. Do not read this file as the `kumoren-hub` schema.

Source of truth: `prototypes/delegation-handoff/schema.sql`. All writers are `prototypes/delegation-handoff/src/db_ffi.erl` (data
transitions, each in one transaction), `runtime_ffi.erl` (session bind/revoke) and test
fixtures (`reset/0`, `db_ffi.erl:173`). SQL is **append-only**: existing statements and
constraints in `schema.sql` are never rewritten in place without a card that says so
([AGENTS.md](../AGENTS.md)).

## 1. Tables

| Table (`schema.sql`) | Key and constraints | What it holds | Written by |
|---|---|---|---|
| `agents` :1 | PK `agent_id`; `kind IN ('personal','team')` | Slice agent records: `team_id`, `owner` | Seed rows only (`schema.sql:7–11`, `reset/0`) |
| `bindings` :13 | PK `(user_id, agent_id, family)`; `family IN ('personal','team','review')` | The only triples for which `bind` may issue a session | Seed rows only |
| `runtime_secret` :27 | PK `secret_id`; `secret` | HMAC key generated at runtime start, never in code | `ensure_secret/0`, `db_ffi.erl:228` |
| `sessions` :32 | PK `session_id`; FK `(user_id, agent_id, family)` → `bindings`; `signature`, `expires_at`, `revoked_at` | Issued sessions; revocation is a timestamp, rows are never deleted | `runtime_ffi.erl:28–33` (`create_session`, `set_session_signature`), `revoke_session/1`, `db_ffi.erl:1216` |
| `slots` :45 | PK `agent_id` → `agents`; `active_call_id`, `version` | The one WIP slot (WIP=1) per agent and its CAS version | `admit_inserts` :441, `insert_outcome` :759, `cancel_call` :1243, `recover_orphan_row` :1371 |
| `cards` :52 | PK `card_id`; FK `agent_id`; `call_id UNIQUE`; `state`, `version`, `review_revision`, `reviewer`, `current_run_id`, `result_revision`, `evidence_digest` | The Planner card and review state of one call | `ensure_card` :495, `admit_inserts` :441, `insert_outcome` :759, `change_reviewer` :1030, `resubmit` :1068, `accept_review` :1133, `cancel_call` :1243 |
| `blockers` :69 | PK `(card_id, blocker_card_id)`, both FK `cards` | Remaining blockers checked at admission; a blocker already `done` does not block | Test fixtures / `create_card/5` :610 |
| `calls` :75 | PK `call_id`; `chain_id`, `caller_agent`, `target_agent`, `principal`, `state`, `run_id`, `card_id`, `result_revision`, `caller_session`, `ack`, `created_at` | One synchronous delegation call | `admit_inserts` :441, `insert_outcome` :759, `cancel_call` :1243, `recover_orphan_row` :1371 |
| `runs` :91 | PK `run_id`; FK `card_id`; `call_id UNIQUE` FK `calls`; `UNIQUE (card_id, intent_id)` | One execution of a card for a call: `payer`, `model`, `maximum`, `state` | `admit_inserts` :441, `insert_outcome` :759, `cancel_call` :1243, `recover_orphan_row` :1371 |
| `reservations` :105 | PK `reservation_id`; `run_id UNIQUE` FK `runs`; `payer`, `model`, `maximum`, `state` | Budget reservation for one run | same three places as `runs` |
| `queue` :114 | PK `queue_id`; `run_id UNIQUE` FK `runs`; `position bigserial` | Admission queue entry for the target agent | same three places as `runs` |
| `planner_steps` :122 | PK `(card_id, idx)`; FK `card_id`; `op`, `output`, `executed_at` | Private Planner steps; served only to the card's `planner_owner` | `prepare_steps/4` :633, `execute_steps/4` :660 |
| `results` :131 | PK `call_id` FK `calls`; `card_id`, `run_id`, `revision`, `digest`, `payload` | Immutable outcome of a call | `insert_outcome` :759 |
| `inbox` :141 | PK `inbox_id`; FK `call_id`; `UNIQUE (call_id, agent_id)`; `delivered_at` null until ack | Exactly one delivery per call to its caller | `insert_outcome` :759, `receive_delivery` :1174 |
| `charges` :152 | PK `charge_id`; `call_id UNIQUE` FK `calls`; `run_id`, `amount` | Exactly one charge per call | `insert_outcome` :759 |
| `reviews` :160 | PK `review_id`; FK `card_id`; `run_id`, `result_revision`, `digest`, `reviewer`, `state`, `revision` | Review requests over result revisions | `insert_outcome` :759, `change_reviewer` :1030, `resubmit` :1068, `accept_review` :1133 |
| `task_events` :171 | PK `seq bigserial`; FK `card_id`; `audience IN ('shared','planner')`; `payload` | Append-only event log; `planner` events are visible only to the card's `planner_owner` | `record_event/5` :111, `record_shared/4` :117 |

Slice states: `cards.state` is `todo`, `in_progress`, `in_review` or `done`; `calls.state`
is `running`, `committed`, `cancelled` or `rolled_back`; `runs.state` is `running`,
`succeeded`, `cancelled` or `rolled_back`; `reservations.state` is `held`, `settled` or
`released`; `queue.state` is `queued`, `done` or `cancelled`; `reviews.state` is
`requested`, `accepted` or `superseded`.

## 2. Allowed transitions

Each row is one transaction with `SELECT … FOR UPDATE` on the affected rows in `db_ffi.erl`.

| Transition | Function | Writes |
|---|---|---|
| Admit a call | `admit_call_session/10` :323 → `admit_inserts` :441 | Insert `calls` (`running`), `runs` (`running`), `reservations` (`held`), `queue` (`queued`); set `slots.active_call_id` and bump `slots.version`; set `cards.current_run_id`, `cards.state='in_progress'`, bump `cards.version` |
| Refuse admission | same | No row: `busy`, `blocked` or `denied` returns before writes (a refusal leaves no `inbox`, `charges` or `runs` row, [prototypes/delegation-handoff/README.md](../prototypes/delegation-handoff/README.md)) |
| Commit a result | `commit_call/5` :729 → `insert_outcome` :759 | Insert `results`, `inbox` (`delivered_at` NULL), `charges`; `calls.state='committed'`, `ack=false`, `result_revision=1`; `runs.state='succeeded'`; `reservations.state='settled'`; `queue.state='done'`; release slot (`active_call_id=NULL`, version+1); card → `done` if no `reviewer`, else `in_review` + new `reviews` row (`requested`) |
| Commit retry | `commit_call/5` :729 | Existing result with the same digest is returned; a different digest is `conflict` |
| Change reviewer | `change_reviewer/4` :1030 | Pending `reviews` → `superseded`; card → `in_progress`, `review_revision` and `version` bumped; the old reviewer loses access ([§7.6.2 rule 1](spec/07-team-agents-and-tasks.md#762-rules)) |
| Resubmit same evidence | `resubmit/4` :1068 | New `reviews` row (`requested`) at the current revision; no new run, no second charge ([§7.7](spec/07-team-agents-and-tasks.md#77-return-for-rework)) |
| Accept review | `accept_review/3` :1133 | `reviews.state='accepted'`; card → `done` |
| Deliver to caller | `receive_delivery/4` :1174 | Sets `inbox.delivered_at=now()` and `calls.ack=true` only while `delivered_at IS NULL`; a second call is refused |
| Stop a session | `stop_call/1` :1227 → `cancel_call` :1243 | `calls` (`cancelled`), `runs` (`cancelled`), `reservations` (`released`), `queue` (`cancelled`), slot released, card → `todo`, `current_run_id=NULL`, `call.cancelled` event |
| Recover after restart | `recover_orphans/0` :1350 | A run that never committed is rolled back: `runs` (`rolled_back`), `reservations` (`released`), `queue` (`cancelled`), `calls` (`rolled_back`), slot released, card → `todo`; if the caller session is revoked, `cancel_call` semantics instead (`cancelled`) |
| Revoke a session | `revoke_session/1` :1216 | Sets `sessions.revoked_at`; later binds, asks and commits with that session are refused |

## 3. Invariants

1. **WIP = 1 per agent.** `slots` has one row per agent; `active_call_id` is set only by
   admission and cleared on commit, cancel or recovery. The competing admitter fails the
   slot check and gets `Busy`.
2. **One outcome per call.** `results` is keyed by `call_id`, `inbox` is unique by
   `(call_id, agent_id)`, `charges` is unique by `call_id`. A commit retry cannot create a
   second result, a second delivery or a second charge.
3. **Exactly-once delivery.** `inbox.delivered_at` is set only when null
   (`db_ffi.erl:1174`); `calls.ack` mirrors it.
4. **A refusal writes nothing.** Authorization (`runtime_ffi.erl:57–81`,
   `exchange_ffi.erl:146`), slot, blocker and expected-version checks run before inserts.
5. **Principals come from sessions.** `calls.principal`, `runs.principal`, `cards.principal`
   come from the verified session, not from request fields ([prototypes/delegation-handoff/README.md](../prototypes/delegation-handoff/README.md)).
6. **Secrets are generated, not seeded.** `runtime_secret.secret` is produced by
   `ensure_secret/0` at start ([prototypes/delegation-handoff/README.md](../prototypes/delegation-handoff/README.md)).
7. **History is append-only.** Rows change `state` or timestamps; `results`, `charges`,
   `reviews` (as new rows per revision) and `task_events` are never edited away.
8. **Private Planner state is not shared.** `planner_steps` and `task_events` with
   `audience='planner'` are readable only by the card's `planner_owner` ([prototypes/delegation-handoff/README.md](../prototypes/delegation-handoff/README.md),
   `exchange.gleam:49`, `:111–149`).

## 4. Slice versus hub

This file documents `prototypes/delegation-handoff/schema.sql` only. The hub schema in the specification has
more tables and a different owner model:

| Slice table | Grows into (spec) |
|---|---|
| `agents` | The agent record of [§7.2.1](spec/07-team-agents-and-tasks.md#721-agent-record) (owner, accountable admin, kind personal/team/service) |
| `cards` | `tasks` ([§7.6.1](spec/07-team-agents-and-tasks.md#761-data-model)) plus private Planner cards ([ADR-0024](adr/0024-private-team-agent-state-single-steward.md)); hub statuses `backlog`, `todo`, `in_progress`, `blocked`, `in_review`, `done`, `cancelled` |
| `blockers` | `task_relations` (`blocks`, `relates`) and the blocked rules of [§7.6.2](spec/07-team-agents-and-tasks.md#762-rules) |
| `calls` | Delegation calls and chain audit of [§7.4](spec/07-team-agents-and-tasks.md#74-synchronous-delegation-closes-b02), [§7.5](spec/07-team-agents-and-tasks.md#75-audit-of-delegation-chains); no `calls` table is listed in §7.6.1 |
| `runs` | `task_runs` ([§7.6.1](spec/07-team-agents-and-tasks.md#761-data-model), [§7.6.4](spec/07-team-agents-and-tasks.md#764-runs)) with turn, job, operation keys, cost and actual model |
| `reviews` | `task_reviews` (`requested`, `accepted`, `returned`, `superseded`) and the rework rules of [§7.7](spec/07-team-agents-and-tasks.md#77-return-for-rework) |
| `task_events` | `task_events` ([§7.6.1](spec/07-team-agents-and-tasks.md#761-data-model)), append-only |
| `sessions`, `runtime_secret`, `bindings` | Hub identity and session store under `hub` schema; rows carry RLS by owner ([§11.7](spec/11-company-infrastructure.md#117-postgresql), [ADR-0004](adr/0004-state-in-postgres.md)) |
| `results`, `inbox`, `charges`, `reservations`, `queue`, `planner_steps` | Slice-local forms of commit/outbox/delivery, reservation and settlement ([§10.7](spec/10-models-and-compute.md#107-reservation-and-settlement)), private Planner state ([ADR-0024](adr/0024-private-team-agent-state-single-steward.md)) |

Hub tables that do not exist in the slice at all: `boards`, `task_triggers`,
`task_relations`; the Oban schema `oban`; Hindsight's separate database. The hub layout
(`hub` + `oban` schemas in one database, Elixir-owned `Ecto.Multi`, RLS, migration job)
is [§11.7](spec/11-company-infrastructure.md#117-postgresql),
[§13.6.2](spec/13-operations-and-recovery.md#1362-hub-and-oban-in-one-database) and
[ADR-0038](adr/0038-module-contracts.md); it is not implemented in `prototypes/delegation-handoff/`.
