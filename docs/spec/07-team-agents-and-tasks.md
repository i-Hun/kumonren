# 7. Team agents, delegation and tasks

Surfaces: [§19.1](19-workspace.md#191-product-boundaries-and-provenance).

## 7.1 Building blocks and provenance

See [§3.2](03-components.md#32-full-provenance-table).

## 7.2 Agent kinds

|Property|Personal|Team|Service|
|---|---|---|---|
|Owner|user|team; admin contact: notices only, needs successor|named human; revoked → `suspended` until reassigned|
|Started by|user|members, `agent.call` grantees|schedules, webhooks, task runs, delegation|
|Rights|user ∩ profile|caller or team grant ∩ profile|same; own schedules: service grants ∩ owner's current rights|
|Delegation target|**no**|yes|yes|
|Payer|user|root accounts (§10.7); team for team schedules|root accounts; sponsoring team for own runs|
|Mattermost|DM|DM, bound channels, mentions|notifications|

- Team credentials only via a turn-narrowable selector (§7.4.3).
- One turn per agent ([§4.5.2](04-planes-and-contracts.md#452-rules)); round robin per principal, `agent.queue_max_per_principal` = 3.
- One session per conversation; private state in `ta:` ([§8.5](08-memory-and-knowledge.md)).

### 7.2.1 Agent record

`agent_id`, `kind`, `team_id`, `owner_principal` (null for team), `accountable_admin_principal` (team only), `name`, `description` (shown to callers), `profile_version`, `runtime_pin`, `delegation` (§7.4.6), monthly `budget{soft,hard,alert_at}`, `state` (§6 plus `suspended`, `disabled`), `version`.

## 7.3 Screens: agents and team settings

- 06 Agents: `GET /api/v1/agents`, `…/runtime`, `POST …:wake`; `PUT …/owner` (service), `PUT …/accountable-admin` (team) with `expected_version`; others get `403`.
- 07 Team: IdP members only; `PUT` profile, delegation-policy, budget, steward via [§4.12](04-planes-and-contracts.md#412-epoch-checked-mutations); stale → `version_conflict`.

## 7.4 Synchronous delegation (closes B02)

A call never widens rights, changes payer or outlives itself.

### 7.4.1 Shape of a call

- `ask_agent` creates a `pending_call` checkpoint; caller turn `paused`; outcome arrives in a continuation ([§6.7](06-hermes-lifecycle.md#67-resume-api)); no callbacks.

### 7.4.2 Chain, depth and identifiers

- `chain_id` minted at the first call; `parent_call_id` null per root edge.
- `(chain_id, call_id, target_agent_id)` binds the immutable original principal and parent; `call_id` reused on retry and failover.
- Depth > 2 → `depth_limit`; target on active path → `cycle`; personal → `target_personal`; second pending → `call_pending`.

### 7.4.3 Rights at each hop

R_k = U_now ∩ R_{k−1} ∩ T_k; U_now reread each hop and heartbeat.

- Tools: stricter approval wins; terminal off.
- Rows: gateway-enforced narrowable selector ([§9](09-registry-skills-mcp.md)), else removed; required → `narrowing_impossible`.
- Memory: fresh empty `ta:` per call.
- Audience: intersected; empty → `audience_exceeded`.
- Model: explicit only (`model_not_selected`, `model_not_allowed`); actual route recorded.
- Approvals: [§5.9](05-identity-and-security.md#59-approvals) to the original human; expiry ≤ deadline; nonhuman root cannot consent.
- Token: `act` = original caller, `kch`; gateways reject depth > 2; refresh only narrows.

### 7.4.4 What a hop inherits

Taint. Deadline = min(requested, parent − 10 s), default 5 min, max `delegation.max_deadline` 15 min. Root cancel cancels descendants. Budget: sublimit of the §10.7 root reservation. IdP check per hop; `deferred` → `idp_unavailable`.

### 7.4.5 Busy targets

`delegation.queue_max` 4, `queue_wait` 30 s → `target_busy` (429, no auto-retry, no preemption).

### 7.4.6 Delegation policy of an agent

`callable_by` (team), `may_call` (empty), `required_tools`, `max_cost_per_call` (0.50), `answer_audience` (caller; empty = nobody). Depth and personal ban are fixed.

### 7.4.7 Contract

1. `GET /v1/delegation/targets`.
2. `POST /v1/turns/{turn_id}/checkpoints` `pending_call`; attachments saved first.
3. Fenced admission commits checkpoint, `delegation_calls`, audit, allocation and queue; refusal stores the denial only; replay returns the decision.
4. Target: new session, narrowed token.
5. One continuation, reauthorized.

One §4.11.4 transaction per transition, one outcome wins. Ambiguous dispatch holds call and ancestors (`outcome_unknown`) until [§4.14](04-planes-and-contracts.md#414-reconciliation-on-unknown-outcome); never reissued.

Immediate: 403 `delegation_denied` (§7.4.2–7.4.3 reasons, `not_callable`, `target_unavailable`, `deadline_exceeded`), 429 `quota_exhausted` (`budget_insufficient`), 429 `target_busy`, 503 `idp_unavailable`, 403 `principal_revoked`, 409 `turn_cancelled`. Later failures: `token_expired`, `target_failed`. Only `answered` carries content.

### 7.4.8 Forbidden in v1

Delegated scheduling, durable work, BOARD or Planner writes, handoffs, unclassified routes; writes to caller `u:` or `t:`; target messenger posts.

## 7.5 Audit of delegation chains

`call.*` events, including denials and actual model per call; rights in `delegation_hops`; text masked. Screen 08: `GET /api/v1/delegation/chains[/{chain_id}[:export]]`.

## 7.6 Task workspace (board)

Board ≠ Planner ([§19.1](19-workspace.md#191-product-boundaries-and-provenance)).

### 7.6.1 Data model

`boards`, `tasks`, `task_relations` (`blocks`, `relates`), `task_runs` (`execution`/`submission`, `operation_keys`), `task_reviews`, append-only `task_events`, `task_triggers`. Statuses: `backlog`, `todo`, `in_progress`, `blocked`, `in_review`, `done`, `cancelled`.

### 7.6.2 Rules

1. Human owner and reviewer required; changes supersede reviews; reassignment rotates `assignment_revision` and fences runs.
2. Personal-agent assignment needs owner acceptance.
3. Start authority only via §7.6.4.
4. Locked CAS (`version_conflict`); no cross-board edges or cycles; an unfinished blocker or `manual_stop` blocks; only Resume clears it; Cancel seals; `done` and `cancelled` never reopen.
5. Only an accepted review closes as `done`; acceptance is not tool approval (B14).
6. Start supersedes reviews; stale completions rejected.
7. Agents use `tasks.*`; `tasks.set_status` allows `in_progress`, `blocked`, `in_review` only.

BOARD: replay-safe; assignment grants no run or budget; no Planner data. Submission atomically binds run, revision, digest and reviewer; a human `submission` costs zero.

### 7.6.3 Task workspace and artifacts

Pin `workspace_ref`, `plan_digest` per run ([ADR-0039](../adr/0039-verification-reserve.md)); checks come from pinned plans only. Verified save before success ([§6.6.5](06-hermes-lifecycle.md#665-durability-promises)); never substitute.

### 7.6.4 Runs

Require `task.run`, acceptance, explicit model and §10.7 admission. Triggers need the owner's offline grant; personal target only by its owner. Commit atomically; failed runs never submit; record operation keys ([§4.13](04-planes-and-contracts.md#413-operation-keys)).

## 7.7 Return for rework

`:return` (reason) and `:accept` with `expected_version`, current reviewer only. Rework gets prior operations; unknowns reconciled first; same intent → stored outcome. `tasks.max_returns` = 5.

## 7.8 Mattermost integration

### 7.8.1 Bot, connection and identity

One vault-stored bot; leader WebSocket; catch-up by `since`; HMAC callbacks; dedup by post id; `/kumoren link` via OIDC only.

### 7.8.2 Threads, conversations and addressing

Conversation key includes the linked human; unlinked authors start nothing. Personal agents: DM only. Edits at most every 1.5 s. Post only if every member is eligible.

### 7.8.3 Approvals in a thread

[§5.9](05-identity-and-security.md#59-approvals): `once` or `session`; first wins (`approval_already_answered`, `approval_stale`); `web_only` has no buttons.

### 7.8.4 Outbound reliability

Keyed Oban sends; an uncertain edit blocks later sends; `outbox_max` 10,000; only the leader sends.

### 7.8.5 Notifications and commands

DMs on assignment, review, return, approval, suspension. `/kumoren link|agents|ask|stop|status|task`.

## 7.9 Failure modes

Failover → §7.4.7 hold.

## 7.10 Acceptance

1. A→B→C: rights narrow per hop; root payer.
2. Hop from C: `depth_limit`, no token.
3. B→A or C→B: `cycle`.
4. Personal target: `target_personal`.
5. Mutual calls end within deadline.
6. Credentials read only caller-team rows.
7. IdP removal stops hops ≤ 30 s.
8. No leftover target work.
9. Actual model audited.
10. Agent cannot set `done`.
11. Rework: one receiver request.
12. Thread E2E: approve once, job, rework without repeated action.
13. Dual approval: one decision.
14. 5-min disconnect: no loss or duplicate.
15. Unlinked user runs nothing.
16. Per-human thread sessions.
17. Admin contact: no implicit grant.
18. Reassignment reuses nothing.
19. BOARD: replay → one event, one charge; invalid submissions denied; save failure → no request.
20. Late revocation leaks nothing; canaries hidden; bad Start reserves nothing.
21. Edge and blocker races: no cycle, no start with blocker, no reopen.
22. Every §7.4.7 code; no second dispatch; final edit kept.

## 7.11 Decision records

Created: [ADR-0023](../adr/0023-synchronous-delegation-v1.md).
