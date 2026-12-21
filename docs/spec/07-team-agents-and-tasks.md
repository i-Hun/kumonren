# 7. Team agents, delegation and tasks

Surfaces: [§19.1](19-workspace.md#191-product-boundaries-and-provenance).

## 7.1 Building blocks and provenance

See [§3.2](03-components.md#32-full-provenance-table).

## 7.2 Agent kinds

|Property|Personal|Team|Service|
|---|---|---|---|
|Owner|user|team; admin contact: notices only, needs successor|named human; revoked → `suspended` until reassigned|
|Started by|user|members, `agent.call` grantees|schedules, webhooks, task runs, delegation|
|Turn principal|user|original caller, human starter or checked team grant (team schedules)|original caller or human starter; own schedules and webhooks: service principal (`act.kind = service_agent`)|
|Rights|user ∩ profile|caller or team grant ∩ profile|same; own schedules: service grants ∩ owner's current rights|
|Delegation target|**no**|yes|yes|
|Payer|user|root accounts (§10.7); team for team schedules|root accounts; sponsoring team for own runs|
|Mattermost|DM|DM, bound channels, mentions|notifications; mention only if team admin enables|

- Team credentials only via a turn-narrowable selector (§7.4.3).
- One turn per agent ([§4.5.2](04-planes-and-contracts.md#452-rules)); round robin per principal, `agent.queue_max_per_principal` = 3.
- One session per conversation; private state in `ta:` ([§8.5](08-memory-and-knowledge.md)).
- Profile changes are versioned and apply between turns; a running turn keeps its starting version.

### 7.2.1 Agent record

`agent_id`, `kind`, `team_id` (`team_…`, null for personal), `owner_principal` (null for team), `accountable_admin_principal` (team only), `name`, `description` (shown to callers), `profile_version`, `runtime_pin`, `delegation` (§7.4.6), monthly `budget{soft,hard,alert_at}` (`{soft, hard, alert_at}` per month), `state` (§6 plus `suspended`, `disabled`), `version`.

## 7.3 Screens: agents and team settings

- 06 Agents (short `…/runtime`, `POST …:wake`, `PUT …/owner`, `PUT …/accountable-admin`): `GET /api/v1/agents?team_id=&kind=&state=&after=`, `GET /api/v1/agents/{agent_id}/runtime`, `POST /api/v1/agents/{agent_id}:wake`, `PUT /api/v1/agents/{agent_id}/owner` (service), `PUT /api/v1/agents/{agent_id}/accountable-admin` (team), both with `expected_version`, `GET /api/v1/delegation/chains?agent_id=`; others get `403`. New service owner → suspended agent returns to `asleep`; changing the accountable admin does not suspend.
- 07 Team: IdP members only; `GET /api/v1/teams/{team_id}`; `GET|PUT /api/v1/agents/{agent_id}/profile` (read `GET /api/v1/agents/{agent_id}/profile`; save with `expected_version`, `Idempotency-Key`: a retried save applies once); `PUT /api/v1/agents/{agent_id}/delegation-policy`; `PUT /api/v1/teams/{team_id}/budget`; `PUT /api/v1/teams/{team_id}/steward`; all via [§4.12](04-planes-and-contracts.md#412-epoch-checked-mutations); stale → `version_conflict`; budget-service failure keeps previous limits active.

## 7.4 Synchronous delegation (closes B02)

A call never widens rights, changes payer or outlives itself.

### 7.4.1 Shape of a call

- `ask_agent(target, question, attachments?, max_cost?, deadline_s?)` creates a `pending_call` checkpoint; caller turn `paused`; outcome arrives in a continuation ([§6.7](06-hermes-lifecycle.md#67-resume-api)); no callbacks.

### 7.4.2 Chain, depth and identifiers

- `chain_id` (`chn_…`) minted at the first call; `parent_call_id` null per root edge.
- `(chain_id, call_id, target_agent_id)` binds the immutable original principal and parent. `call_id` persisted once per logical `ask_agent` step (checkpoint key, payload digest), reused on retry, resume and failover; rebinding rejected; a second deliberate step gets a new ID even with identical arguments.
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

Taint propagates down; a tainted answer taints the caller's turn. Deadline = min(requested, parent − 10 s), default 5 min, max `delegation.max_deadline` 15 min. Root cancel cancels descendants within one control poll. `max_cost` defaults to the target's `max_cost_per_call`, capped by the remaining parent allocation; sublimit of the §10.7 root reservation, never a second hold or target debit. IdP check per hop; `deferred` → `idp_unavailable`.

### 7.4.5 Busy targets

`delegation.queue_max` 4, `delegation.queue_wait` 30 s (never more than the call deadline) → `target_busy` (429, no auto-retry, no preemption).

### 7.4.6 Delegation policy of an agent

`callable_by` (team), `may_call` (empty), `required_tools`, `max_cost_per_call` (0.50), `answer_audience` (caller; empty = nobody). Depth and personal ban are fixed.

### 7.4.7 Contract

1. `GET /v1/delegation/targets`.
2. `POST /v1/turns/{turn_id}/checkpoints` with `kind: pending_call`, body `{target_agent_id, question, attachments, max_cost, deadline_s}`; attachments saved first, passed as immutable read-only references; only the hub reads S3.
3. Fenced admission commits checkpoint, `delegation_calls`, audit, allocation and queue; refusal stores the denial only; replay returns the decision.
4. Target turn `kind: input` (question, attachments): new session, narrowed token.
5. One continuation, reauthorized; cancelled or revoked callers do not resume.

One §4.11.4 transaction per transition, one outcome wins. Ambiguous dispatch holds call and ancestors (`outcome_unknown`) until [§4.14](04-planes-and-contracts.md#414-reconciliation-on-unknown-outcome); never reissued.

Stages `requested → queued → running`; after admission the reason goes into the stored outcome, not a second HTTP response; no automatic new call. Outcomes: `denied`, `target_busy`, `failed` (`idp_unavailable`, `token_expired`, `target_failed`), `cancelled` (`principal_revoked`, `turn_cancelled`), `expired` (`deadline_exceeded`), `answered`. Only `answered` carries content; clarification is an answer, not a mailbox or extension. Audience checked before start and before return.

Immediate: 403 `delegation_denied` (§7.4.2–7.4.3 reasons, `not_callable`, `target_unavailable`, `deadline_exceeded`), 429 `quota_exhausted` (`budget_insufficient`), 429 `target_busy`, 503 `idp_unavailable`, 403 `principal_revoked`, 409 `turn_cancelled`.

### 7.4.8 Forbidden in v1

Delegated scheduling, durable work, BOARD or Planner writes (incl. `tasks.create_subtask`, `tasks.assign`, comments, returns), handoffs, unclassified routes; jobs unless call-bound and stoppable within the deadline; writes to caller `u:` or `t:`; target messenger posts.

## 7.5 Audit of delegation chains

Every call is audited, including denials with no call row:

- `call.requested`: `chain_id`, `call_id`, `parent_call_id`, `depth`, caller, target, original caller, payer, question digest, attachment refs.
- `call.denied`: plus `reason`, failed rule, rights dimension.
- `call.started`: narrowed-rights digest, token `jti`.
- `call.answered|failed|cancelled|expired|target_busy|outcome_unknown` (`call.failed`, `call.expired`, `call.target_busy`, `call.outcome_unknown`, …): duration, reserved and settled cost, actual model and route per model call, tool-call count, approval ids, artifacts with audience.

Rights in `delegation_hops`; text masked. Screen 08: `GET /api/v1/delegation/chains[/{chain_id}[:export]]`; list `GET /api/v1/delegation/chains?agent_id=&principal=&decision=&after=`, export `GET /api/v1/delegation/chains/{chain_id}:export`.

## 7.6 Task workspace (board)

Board ≠ Planner ([§19.1](19-workspace.md#191-product-boundaries-and-provenance)).

### 7.6.1 Data model

- `tasks`: `task_id`, `board_id`, `number`, `title`, `description`, `acceptance_criteria`, `status`, `blocked_from`, `manual_stop`, `assignment_revision`, `accepted_by`, `current_run_id`, `assignee`, `accountable_owner`, `reviewer` (humans), `due_at`, `parent_task_id`, `budget`, `workspace_ref`, `version`.
- `task_runs`: `kind` (`execution`, `submission`), `assignment_revision`, `principal`, `agent_id`, `turn_id`, `job_id`, `workspace_ref`, `status` (`running`, `pending_approval`, `pending_job`, `pending_call`, `succeeded`, `failed`, `cancelled`, `returned`), `result_revision`, `result_digest`, `cost_reserved`, `cost_settled`, `model_actual`, `operation_keys`.
- `task_reviews`: `run_id`, `result_revision`, `result_digest`, `reviewer`, `state` (`requested`, `accepted`, `returned`, `superseded`), `reason`, `decided_at`.
- `boards`, `task_relations` (`from_task`, `to_task`, `kind`: `blocks`, `relates`), append-only `task_events` (references, no payload), `task_triggers` (`cron`, `webhook`).

Statuses: `backlog`, `todo`, `in_progress`, `blocked`, `in_review`, `done`, `cancelled`.

### 7.6.2 Rules

1. Human owner and reviewer required; changes supersede reviews; reassignment rotates `assignment_revision` and fences runs.
2. Personal-agent assignment needs owner acceptance.
3. Start authority only via §7.6.4.
4. Lock board, then tasks in ID order; CAS (`version_conflict`); no cross-board edges or cycles; no new blockers on active runs or terminal tasks; recompute all incoming `blocks` in the same transaction. A predecessor not `done` (even `cancelled`, until unlinked) or `manual_stop` blocks; on first block persist `blocked_from` once. While blocked reject Start, submission, acceptance, Return and status bypass. Only Resume clears `manual_stop`; restore the saved status only when no cause remains. Manual block or Stop fences work and cancels waits; Cancel seals `cancelled` and supersedes reviews; `done` and `cancelled` never reopen.
5. Only an accepted review closes as `done`; acceptance is not tool approval (B14).
6. Start supersedes reviews; stale completions rejected.
7. MCP `tasks`: `tasks.list`, `tasks.get`, `tasks.comment`, `tasks.set_status` (`in_progress`, `blocked`, `in_review` only), `tasks.attach_artifact`, `tasks.create_subtask`, `tasks.assign`, `tasks.return_result`. An agent never sets `done` or accepts its own review.

**BOARD:**

- Check `task.create`, `task.assign`, membership, recipient policy, source audiences, human owner/reviewer; bind actor and mutation ID to content: replay returns the receipt, changed content conflicts.
- Reauthorize on read and delivery; no text or private metadata in wake hints. Assignment grants no run, delegation, budget, offline authority or context access.
- `tasks.return_result` carries only the shared bundle, board run and result revision: no Planner status, links, counts, notes, `ta:` or source session IDs. A may ask for changes, never accept. A notification never runs an agent.

**Submission:** one transaction; a bare status change cannot submit.

- `execution`: agent, exactly one primary turn or job; commit only after successful finish, bound to its verified output digest; never a synthetic success.
- `submission`: authenticated human assignee only; `succeeded` with null agent, turn, job, model, workspace, zero cost; no courier or reassignment relabels agent output.
- Dedup by assignment and submission intent; append revision, digest, `requested` review and `in_review` atomically; a failed check leaves no partial submission. Accept and Return need the exact current tuple; an old review ID is rejected even with a fresh version.

### 7.6.3 Task workspace and artifacts

Pin `workspace_ref`, `plan_digest` per run (also referenced from job `inputs.artifacts`) ([ADR-0039](../adr/0039-verification-reserve.md)); check definitions only from the pinned pack or project revision, never the candidate checkout.

- `/work/tasks/<task_number>` (personal): verified committed explicit save of exact final bytes before run success or submission, else withhold both ([§6.6.5](06-hermes-lifecycle.md#665-durability-promises)).
- Team/service: immutable caller-scoped artifact refs; no writable task directory, shell or background process. Jobs get only declared inputs.
- Artifacts carry SHA-256 and `artifacts.retention`; ACL check on attach and retrieval; upload failure → "not retained"; never substitute.

Screen 09 cards: number, title, assignee and kind, due date, `blocked by #N`, approval-pending badge.

API (09, 10): `GET /api/v1/boards/{board_id}/tasks?status=&assignee=&after=`, `GET|POST /api/v1/boards/{board_id}/tasks`, `GET /api/v1/tasks/{task_id}`, `POST /api/v1/tasks/{task_id}:move` (`status`, `expected_version`), `POST /api/v1/tasks/{task_id}/relations` (`POST …/relations`), `GET|POST /api/v1/tasks/{task_id}/runs` (`GET /api/v1/tasks/{task_id}/runs`), `POST /api/v1/tasks/{task_id}/runs/{run_id}:cancel` (`POST …/runs/{run_id}:cancel`), `POST /api/v1/tasks/{task_id}/comments` (`POST …/comments`), `GET /api/v1/artifacts/{artifact_id}`; SSE topic `team:{id}:tasks`.

### 7.6.4 Runs

Require `task.run`, acceptance, explicit model and §10.7 admission, checked before reservation and at dispatch (incl. rework). A trigger uses the accountable owner's unexpired offline grant bound to task, assignment, target, trigger revision, model, root payer and maximum; a webhook is not a grant. Personal target: starter must be its current owner, else no trigger. Reject principal, grant or payer mismatch before allocation. No agent Start for a human assignee. Commit atomically; failed runs never submit; no qualifying result → stay `in_progress`; never synthesize a review from status; record operation keys in `task_runs.operation_keys` ([§4.13](04-planes-and-contracts.md#413-operation-keys)).

## 7.7 Return for rework

1. `POST /api/v1/tasks/{task_id}/reviews/{review_id}:return` (`reason` ≥ one sentence, `expected_version`): review and run `returned`, task `in_progress`.
2. Return starts nothing; agent rework needs a §7.6.4 Start. Payload: reason, previous final answer and artifacts, performed operations with outcome (`succeeded`, `failed`, `unknown`) and receiver refs.
3. Rework references a prior intent (stored outcome, no dispatch) or a new human-confirmed intent; no implicit intent from run, turn or tool-call IDs; changed parameters under an old intent rejected; unknowns reconciled first.
4. Use the returned execution's exact workspace pin; missing pin refused.
5. After `tasks.max_returns` (5) the accountable owner must reassign or cancel.
6. `POST /api/v1/tasks/{task_id}/reviews/{review_id}:accept` (`expected_version`), current human reviewer only: review `accepted` and task `done` atomically.

## 7.8 Mattermost integration

### 7.8.1 Bot, connection and identity

Hub-only adapter; pods expose no messenger gateway. One vault-stored bot; leader `/api/v4/websocket` (`posted` events); commands to `/channels/mattermost/commands`, actions to `/api/v1/channels/mattermost/actions` (slash token + HMAC). Catch-up via `GET /api/v4/channels/{channel_id}/posts?since=` with a per-link cursor incl. new DMs and newly bound channels. Dedup by post id (`channel_events` unique key). `/kumoren link` via OIDC only, stores `(mattermost_user_id, principal)`; no e-mail or username matching; revoked principal → link disabled.

### 7.8.2 Threads, conversations and addressing

- Addressing: DM → personal agent (`/kumoren ask <agent>` for a team agent); bound channel `@kumoren` → bound team agent; any bot channel `@kumoren <agent-name>` or `/kumoren ask <agent-name>` → named team agent. One conversation per (thread root, linked human); a new top-level DM starts a new one.
- Key `(installation, team, channel, thread root, agent, linked human)`; turn principal = post author; unlinked authors start nothing.
- No model selected → private model-picker link, no model call; never inherit another author's model.
- Personal agents: DM only; channel mention refused ephemerally.
- Post only if every member is eligible, else DM only a verified eligible author; empty audience blocks text, previews, links, attachments everywhere.
- Binding: `PUT /api/v1/teams/{team_id}/channel-bindings/{channel_id}`.
- Placeholder edited via `PUT /api/v4/posts/{post_id}/patch` at most every 1.5 s, then follow-up posts; protected files only as a reader-checked hub link.
- `/kumoren stop` or Stop cancels the turn and its chain.

### 7.8.3 Approvals in a thread

[§5.9](05-identity-and-security.md#59-approvals). Buttons: Approve once, Approve for this session (if policy allows), Deny, Open in browser; never `always`. Recheck HMAC, linked principal, `request_version`, `params_hash`, Hub deadline under the leader epoch with `WHERE state = 'pending'`; first wins (`approval_already_answered`, `approval_stale`); forbidden click → ephemeral refusal; `web_only` has no buttons. Withhold the card if the whole thread audience cannot see it; never revoke by editing a delivered post.

### 7.8.4 Outbound reliability

Sends serialized per logical post under a durable revision fence; Oban key from destination, logical post and (`turn_id`, `seq`) or (`approval_id`, `version`), carried in props. An uncertain edit blocks later sends; a missing search hit alone never allows reposting. `429` → bounded reauthorized retry after `X-Ratelimit-Reset`. Outage queues posts (`channels.mattermost.outbox_max` 10,000), web banner, approvals in browser. Only the leader sends; cutover enables sending by admin flag after old triggers freeze.

### 7.8.5 Notifications and commands

DMs on assignment, review, return, approval, suspension. `/kumoren link|agents|ask|stop|status|task`: `/kumoren link`, `/kumoren agents`, `/kumoren ask <agent> <text>`, `/kumoren stop`, `/kumoren status`, `/kumoren task <number>`.

## 7.9 Failure modes

- Target crash or failover: §7.4.7 hold; queued calls re-validated and kept.
- Caller revoked: chain cancelled, offline grants revoked, `call.cancelled` `principal_revoked`.
- Queue full: `target_busy`; `delegation_target_busy_total` alerts the team admin.
- Task approval past due date: badge, no automatic action.
- Unlinked or wrong Mattermost user action: ephemeral denial, card unchanged.

## 7.10 Acceptance

1. A→B→C: per-hop rights ⊆ parent and user's current rights; payer original user; settled to root accounts, never a target hold.
2. Hop from C: `depth_limit`, no token, denial audited with `chain_id`, `parent_call_id`.
3. B→A or C→B: `cycle`.
4. Personal target (own or other): `target_personal`.
5. Mutual calls in two chains end within the queue wait with answer or `target_busy`; none waits past its deadline.
6. Credential spanning teams X and Y: caller in X reads X rows only; required unnarrowable tool → `narrowing_impossible`.
7. IdP removal stops all hops within one heartbeat (≤ 30 s), tokens revoked.
8. After answer: no target turn, checkpoint, job or process left.
9. Actual model and route audited for every model call.
10. Agent cannot set `done`; `done` needs a human-accepted review; acceptance changes no tool permission.
11. Rework gets reason and performed operations; same operation key → stored result, receiver sees one request.
12. Thread E2E: approve once, job result and cost in thread; return; rework repeats no external action.
13. Same card in Mattermost and browser: one answer, loser "already answered"; against every §5.9.7 state only valid `pending` changes; two approvals → one authorization; winning denial, stale-only or timeout → none.
14. 5-min WebSocket disconnect: no loss or duplicate.
15. Unlinked user runs nothing.
16. Two linked humans in one thread: separate sessions, no history, state or principal leak; unlinked third: no turn.
17. Admin contact: no implicit grant; losing the role needs a successor, no orphan.
18. Reassignment: reuse of private files, approvals, cached output, artifact links denied, also after restore; thread access removed before edit or callback: no disclosure, fallback credential or grant.
19. BOARD round trip, human accepts same revision; replay: one event per intent, no duplicate charge; human B with Return and resubmit: no turn, job or reserve; deny submission without producer, bare status, stale review, null or replaced reviewer; automatic submission → one request; pinned bytes identical; save failure → no request.
20. Revocation before delivery, principal swap, audience loss: no payload, snippet or link anywhere; Planner and `ta:` canaries hidden; Start before acceptance, wrong trigger owner, missing grant or wrong payer: zero reservations, calls, charges.
21. Opposite edges and triangle: cycles rejected; one of two blockers completed during failover, blocker added racing Start: no start with a committed blocker; manual stop kept through final dependency; Cancel vs unblock and late finish: no reopen.
22. Every §7.4.7 code; empty audience and queue overflow start nothing; lost ACK then two deliberate calls: stable retry identity, distinct scopes; assigning C via `tasks` inside B: no task, notification or launch; kill B after dispatch and fail over: hold, no second dispatch; edit 2 delayed past final 3: final kept; ambiguous send blocks next edit.

## 7.11 Decision records

Used: [ADR-0005](../adr/0005-access-layer-and-policy-engine.md), [ADR-0006](../adr/0006-mcp-hub.md), [ADR-0017](../adr/0017-task-workspace.md), [ADR-0018](../adr/0018-hub-and-ui-elixir-liveview.md), [ADR-0022](../adr/0022-background-start-check-and-revocation.md), [ADR-0024](../adr/0024-private-team-agent-state-single-steward.md), [ADR-0026](../adr/0026-hub-leadership-sessions-epoch.md), [ADR-0034](../adr/0034-approval-card-and-scopes.md). Created: [ADR-0023](../adr/0023-synchronous-delegation-v1.md).
