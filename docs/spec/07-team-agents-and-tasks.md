# 7. Team agents, delegation and tasks

See [§19.1](19-workspace.md#191-product-boundaries-and-provenance) for the four product surfaces.

**Purpose.** This chapter specifies the agents that are not personal (team agents and service
agents), the only way one agent may call another in v1 (a synchronous delegated call through the
hub), the audit of delegation chains, the task board on which people and agents share work, the
return of a result for rework, and the Mattermost integration (threads, the bot, approvals). It
closes review blocker **B02**: in v1 a delegated call never widens rights, never changes the payer
and never outlives the call. Everything here is binding for the hub, the Engine, the
gateways and the channel adapter.

## 7.1 Building blocks and provenance

| Building block | Provenance | What we take / write |
|---|---|---|
| Kumoren Engine | own, Gleam/BEAM OTP; [Hermes](https://github.com/NousResearch/hermes-agent) is a historical comparison only | one loop for every agent kind; native `ask_agent` and `tasks.*` tool contracts |
| Assignment model: people and agents as assignees on one board, runs, review | idea — https://github.com/multica-ai/multica | the model only; no code or UI (licence conditions, [ADR-0017](../adr/0017-task-workspace.md)). Multica's model does **not** supply any delegation guarantee; the B02 contract below is ours |
| Restricted agent-to-agent call (`ask_agent`) | idea — https://github.com/TelegramMessenger/Dictator/blob/main/docs/architecture.md | the idea that an agent may ask another agent only through a mediator that applies policy; our code |
| Delegation chain, rights intersection, payer rule, chain audit | own, no reference | hub module `kumoren/delegation` |
| Task workspace (board, task, run, review) | own, no reference | hub module `kumoren/tasks` and the `tasks` MCP server |
| Mattermost REST API v4, WebSocket events, interactive message buttons, slash commands | adopt — https://developers.mattermost.com/api-documentation/ | used unmodified as an external interface; the company runs Mattermost |
| Channel adapter for Mattermost | own, no reference | hub module `kumoren/channels/mattermost` |
| Oban (durable jobs for outbound posts, call deadlines) | adopt — https://github.com/oban-bg/oban | as in the rest of the hub |
| `kumoren-ui` on Vue 3, Nuxt, Pinia, Nuxt UI (agents, team, chain, board and task screens) | Vue — adopt — https://github.com/vuejs/core; Nuxt — adopt — https://github.com/nuxt/nuxt; Pinia — adopt — https://github.com/vuejs/pinia; Nuxt UI — adopt — https://github.com/nuxt/ui | [ADR-0036](../adr/0036-web-ui-vue-nuxt-pinia.md), [chapter 17](17-web-ui.md) |

Rejected platforms and their comparison are in [references.md](../references.md); they are not
repeated here.

## 7.2 Agent kinds

Every agent is a row in `agents` and has at most one agent pod at a time
([chapter 6](06-hermes-lifecycle.md)). The three kinds differ in who may talk to them, whose
rights they use, and who pays.

| Property | Personal agent | Team agent | Service agent |
|---|---|---|---|
| Belongs to | one user | one team | one team |
| Accountable owner | the user | the team itself; a required accountable admin contact has no implicit grant | a human named on the agent (B01: owner revoked → agent `suspended` until a new owner is assigned) |
| Who may start a conversation | the user only | members of the team and principals the team admin grants `agent.call` | nobody interactively by default; schedules, webhooks, task runs and delegated calls |
| Principal of a turn | the user | original principal on delegation, human starter or checked team grant for team schedules | the original principal for delegation or human starter for a manual run; the service principal (`act.kind = service_agent`) for its own schedules and webhooks |
| Rights of a turn | the user's current rights ∩ agent profile | current caller rights or checked team scope, intersected with agent profile | as row above; for its own schedules: service principal grants ∩ owner's current rights |
| Memory banks | `u:` of the user, `t:` of the user's teams (read), `o:`/`o-pages` | `ta:` keyed by caller context, `t:` of its team (read), `o-pages` | same as team agent |
| May be a delegation **target** | **no** | yes | yes |
| May be a delegation **caller** | yes | yes | yes |
| Pays for turns | the user | root accounts (§10.7); team budget for team schedules | root accounts for delegated or human starts; sponsoring team for own service runs |
| Shown in Mattermost | DM with the bot only | DM, bound channels, mentions | task and schedule notifications; not addressable by mention unless the team admin enables it |

Rules common to team and service agents:

1. **No standing credentials that widen access.** A team or service agent may use a team
   credential stored in the vault (team service account of an MCP server) only for a tool whose
   resource selector can be narrowed to the turn's effective rights (7.4.3). If narrowing is not
   possible, the tool is not available in that turn. A service key never widens access.
2. **One turn at a time per agent** ([chapter 4](04-planes-and-contracts.md#452-rules)). Inputs
   from several members queue in the agent's mailbox with per-principal fairness (round robin by
   principal, at most `agent.queue_max_per_principal`, default 3, waiting inputs per principal).
3. **Sessions are per conversation.** A team agent keeps one Engine session per conversation
   (web chat, Mattermost thread, task run or delegated call); it never mixes the history of two
   principals in one session. A Mattermost thread is a shared surface, but its conversation key
   includes the linked human ([7.8.2](#782-threads-conversations-and-addressing)). Private working
   state lives in `ta:` keyed by the caller context and is never served to another user
   ([chapter 8](08-memory-and-knowledge.md)).
4. **Profile changes apply between turns.** A changed profile (prompt, skills, tools, delegation
   policy) is versioned; the running turn finishes with the version it started with.
5. **Team ownership.** A team agent belongs to its team, not to its accountable admin contact.
   The contact receives notices and is checked for the admin role on team grants, but has no
   implicit grant to data, tools, approvals, memory or budget. Losing the role requires naming
   another team admin and does not orphan the agent.

### 7.2.1 Agent record

| Field | Type | Meaning |
|---|---|---|
| `agent_id` | `agt_…` | identifier |
| `kind` | `personal`, `team`, `service` | |
| `team_id` | `team_…` or null | null for personal |
| `owner_principal` | principal or null | accountable human for personal and service agents; null for a team agent |
| `accountable_admin_principal` | principal or null | required for a team agent: the admin contact that receives notices and is checked for team grants; no implicit grant. Null for personal and service agents |
| `name`, `description` | strings | `description` is what other agents see when they choose a delegation target |
| `profile_version` | integer | prompt, skills, tool profile, model policy |
| `runtime_pin` | digest or null | team pin, [chapter 6](06-hermes-lifecycle.md#68-runtime-rollout) |
| `delegation` | object, 7.4.6 | who may call it, whom it may call, limits |
| `budget` | `{soft, hard, alert_at}` per month | for team and service principal runs |
| `state` | lifecycle state of chapter 6 plus `suspended`, `disabled` | |
| `version` | integer | optimistic concurrency for edits (`expected_version`) |

## 7.3 Screens: agents and team settings

![Agents list](mockups/06-agents.png)

**Screen 06 — Agents.** *Role:* every signed-in user sees the agents they may use; team admins see
all agents of their teams; platform admins see all agents with runtime details. *Shows:* name,
kind (personal, team, service), owner (team ownership plus the required accountable admin contact
for a team agent), lifecycle state (sleeping, waking, awake, working, error, suspended), Kumoren Engine and
runtime versions, last turn time, monthly cost; filters by kind, state and team. *Actions:* open
chat, wake, open delegation chains of the agent, open runtime rollout (admins), assign a new owner
to a suspended service agent, change the accountable admin contact for a team agent (team admin).
*API calls:*
`GET /api/v1/agents?team_id=&kind=&state=&after=` (list),
`GET /api/v1/agents/{agent_id}/runtime` (state and versions, [chapter 6](06-hermes-lifecycle.md#673-lifecycle-endpoints)),
`POST /api/v1/agents/{agent_id}:wake`,
`PUT /api/v1/agents/{agent_id}/owner` with `expected_version` (service agents),
`PUT /api/v1/agents/{agent_id}/accountable-admin` with `expected_version` (team agents),
`GET /api/v1/delegation/chains?agent_id=` (link to screen 08). Live state arrives on the UI
event socket (topic `team:{id}`, [chapter 17](17-web-ui.md#175-event-stream)); a reconnect re-reads the list, it does not replay stale events. *States:* **loading** —
skeleton rows, filter bar active; **empty** — "no agents match the filters" with a clear-filters
action; **error/denied** — a member trying to change an owner or accountable admin contact gets
`403 forbidden` with the role
that may do it, and the table stays readable; a registry read failure shows the last list with its
timestamp and disables actions; **recovery** — after a new service owner is assigned, the suspended
agent returns to `asleep` and the next message wakes it; changing the accountable admin contact of a
team agent does not suspend it. The audit event id is shown.

![Team and service agent settings](mockups/07-team.png)

**Screen 07 — Team and service agent settings.** *Role:* team admin edits; members and the
steward read. *Shows:* the team (owner of the agent) and the required accountable admin contact,
members (read from IdP groups; an admin cannot add membership, only roles inside the team such as
steward), the single steward
([chapter 8](08-memory-and-knowledge.md)), agent profile (prompt summary, pinned skills), allowed
tools with scope and approval requirement, data scopes (memory banks, knowledge spaces, object
prefixes), delegation policy (who may call, allowed targets, maximum depth shown as the platform
constant 2, "no personal agents" shown as fixed), monthly budget (soft limit, hard limit, alert
threshold). *Actions:* change accountable admin contact, assign steward, pin or unpin skills,
change tool scopes and approval mode, edit delegation policy, edit budget, save or discard. *API
calls:*
`GET /api/v1/teams/{team_id}` (members, roles, steward),
`GET /api/v1/agents/{agent_id}/profile`,
`PUT /api/v1/agents/{agent_id}/profile` (`expected_version`, `Idempotency-Key`),
`PUT /api/v1/agents/{agent_id}/accountable-admin` (`expected_version`),
`PUT /api/v1/agents/{agent_id}/delegation-policy`,
`PUT /api/v1/teams/{team_id}/budget`,
`PUT /api/v1/teams/{team_id}/steward`. Every save goes through the `Authorizer` and the
epoch-checked mutation path ([chapter 4](04-planes-and-contracts.md#412-epoch-checked-mutations)).
*States:* **loading** — "reading group members and budget"; **empty** — the IdP group has no
members (last sync time shown; the agent is usable by nobody until the group has members);
**error/denied** — a member sees fields read-only and `403` on save; a failure of the budget
service keeps the previous limits active and says so; a concurrent edit returns
`version_conflict` and shows the other change; **recovery** — a retried save applies once
(same `Idempotency-Key`) and shows the audit event id.

## 7.4 Synchronous delegation (closes B02)

[ADR-0023](../adr/0023-synchronous-delegation-v1.md) records the decision. The previous wording
(team agents acting with their own credentials and budget for anyone who calls them, and
agent-to-agent calls deferred) is withdrawn for v1.

![Delegation chain](diagrams/delegation-chain.png)

### 7.4.1 Shape of a call

A **delegated call** is a request from a running turn of agent A (the caller) to agent B (the
target) to answer one question or perform one bounded piece of work, mediated by the hub, with
one decision by the deadline. An unresolved external effect is reported as a hold, not a
retryable failure or permission to resume (§7.4.7). The call is synchronous:

- the caller's tool call does not complete until the outcome arrives; the caller's Engine session
  does nothing else in the meantime;
- the target works only inside the call: when the outcome is delivered (answer, denial, error,
  expiry or cancellation), the target's turn for this call has ended and nothing it started
  continues;
- no callback, subscription or later message from the target to the caller exists.

Mechanically the wait does not hold a pod or a token. On admission the caller's tool call `ask_agent` makes
the Engine create a `pending_call` checkpoint (`POST /v1/turns/{turn_id}/checkpoints`,
[chapter 4](04-planes-and-contracts.md#451-endpoints)); the caller's turn ends `paused`; the
authorized outcome is delivered as the tool result in a continuation turn
([chapter 6](06-hermes-lifecycle.md#67-resume-api)). Calls that finish quickly usually find the
caller still awake; the user sees one continuous answer with a "waiting for ml-review" block.

### 7.4.2 Chain, depth and identifiers

| Term | Definition |
|---|---|
| chain | all calls that descend from one root turn; `chain_id` (`chn_…`) is minted at the first call |
| root | the turn that made the first call; depth 0 |
| call | one edge; `parent_call_id` is null for **each** root edge; depth = caller depth + 1 |
| call identity | `(chain_id, call_id, target_agent_id)`; the Hub binds the immutable original principal and parent to it. Persist `call_id` once per logical `ask_agent` step with its checkpoint key and payload digest; retries, resume and failover reuse it. Reject rebinding. A second deliberate step gets a new ID even with identical arguments. |
| original caller | root human, checked service principal or checked team grant; immutable account binding per §10.7, never the current grant issuer |

Limits fixed for v1 (constants, not settings):

- `depth ≤ 2`: root (0) → B (1) → C (2). After rejecting cycles, a call from C is denied with `depth_limit`.
- **No repeat on the active ancestor path.** Reject a target equal to the caller or any ancestor
  (including the root) with `cycle`. A completed sibling is not an ancestor: A may ask B again.
- **Targets are team or service agents only.** A call to a personal agent, including the
  caller's own, is denied with `target_personal`.
- **One outstanding call per caller turn.** Parallel fan-out from one turn is not in v1; a second
  `ask_agent` while one is pending is rejected with `call_pending`.

### 7.4.3 Rights at each hop

Rights are a vector of four dimensions. For hop *k* the hub computes

> R_k = U_now ∩ R_{k−1} ∩ T_k

where U_now is the original caller's **current** rights (re-read at the start of the hop and at
every heartbeat; new claims and disclosures also check current rights under §5.7), R_{k−1} is the
already-narrowed rights of the parent hop (R_0 = the root turn's rights), and T_k is what the
target's profile allows.

| Dimension | Content | Intersection rule | If it cannot be narrowed |
|---|---|---|---|
| Tools | set of (MCP server, tool, scope) and terminal mode (off for team/service targets, §6.2) | set intersection by server, tool and scope; approval mode takes the stricter of the two | tool removed from the hop |
| Data rows | for every resource-bearing tool: the selector (projects, schemas, prefixes, row filters) | intersection of selectors; the MCP gateway enforces the narrowed selector on every call (the tool must declare a narrowable selector in its registry entry, [chapter 9](09-registry-skills-mcp.md)) | the tool is removed; if the target declares the tool as required, the call is denied with `narrowing_impossible` |
| Memory | banks and operations (`read`, `retain`, `propose`) | intersection; the target additionally gets a fresh, empty `ta:` scope for this call identity (§7.4.2) and principal under [§8.5](08-memory-and-knowledge.md), with no inherited facts and no read of any parent or other caller's `ta:`; nothing else private | bank removed |
| Answer audience | the set of principals who may see the answer | intersection of the parent's audience and the target's allowed audience; the answer travels only back up the chain | deny content delivery (`audience_exceeded`), including to the caller |

Additional rules:

- **Service credentials never widen.** A target's team credential is used only through the
  narrowed selector. A credential that cannot carry the selector (e.g. a key with whole-database
  access and no row filter support in the MCP server) makes the tool unavailable for that hop.
- **Models.** Carry the caller's explicit selection (`mdl`) through the chain. Check the
  target profile and original caller's current rights at each hop. No selection means
  `model_not_selected`; disallowed means `model_not_allowed`. Never choose the first permitted
  model. There is no silent fallback ([chapter 10](10-models-and-compute.md)). The actual model and route are
  recorded per hop.
- **Approvals inside a hop.** Apply [§5.9](05-identity-and-security.md#59-approvals), including
  human-only actions, scopes and TTL. Show the chain to the eligible original human, not a
  service target's owner. Cap expiry at the call deadline. A nonhuman root cannot supply consent.
- **Turn token per hop.** Each hop gets its own turn token with `sub` = target agent, `act` = the
  original caller, and the `kch` claim (`chain_id`, `call_id`, `depth`, payer). Gateways reject a
  `kch` whose depth exceeds 2. The token encodes the narrowed scopes; refresh at heartbeat can only
  keep or narrow them.

### 7.4.4 What a hop inherits

| Inherited | Rule |
|---|---|
| Taint | if any input in the chain is tainted, every later hop is tainted; a tainted answer taints the caller's turn on return |
| Deadline | child deadline = min(caller's requested deadline, parent deadline − 10 s); default 5 minutes, maximum `delegation.max_deadline` (default 15 minutes) |
| Cancellation | cancelling the root (Stop, revocation, deadline) cancels every descendant within one control poll; a cancelled hop returns `cancelled` |
| Budget | `max_cost` defaults to the target's `max_cost_per_call`; cap each hop by both that ceiling and the remaining parent allocation. Model and compute share the [§10.7](10-models-and-compute.md) root reservation; allocate sublimits, never a second hold or a target debit. |
| Background start check | every hop and every continuation inside a hop runs the IdP check of [chapter 5](05-identity-and-security.md); `deferred` within a call means the call fails with `idp_unavailable` rather than waiting beyond the deadline |

### 7.4.5 Busy targets

A team agent runs one turn at a time. A call to a busy target waits in a bounded queue:
`delegation.queue_max` (default 4 waiting calls per target) and `delegation.queue_wait`
(default 30 s, never more than the call deadline). If the queue is full or the wait expires, the
call ends with `target_busy` (`429`, not retried automatically). Waiting calls never preempt a
running turn. Two agents calling each other in different chains therefore either both get answers
or one gets `target_busy`; neither waits without bound.

### 7.4.6 Delegation policy of an agent

| Field | Meaning | Default |
|---|---|---|
| `callable_by` | groups or teams whose principals may call this agent | members of the owning team |
| `may_call` | list of agent ids this agent may call | empty (no outbound calls) |
| `required_tools` | tools without which the call must be denied rather than degraded | empty |
| `max_cost_per_call` | budget ceiling of one call | 0.50 in the configured currency |
| `queue_max`, `queue_wait` | 7.4.5 | 4, 30 s |
| `answer_audience` | who may see answers produced by this agent | original caller only if omitted; explicit empty = nobody |

The maximum depth and the ban on personal targets are not fields; they cannot be changed.

### 7.4.7 Contract

Runtime side, tool `ask_agent(target, question, attachments?, max_cost?, deadline_s?)`:

1. Discovery: `GET /v1/delegation/targets` (turn token) returns the targets this turn may call —
   the intersection of the caller agent's `may_call`, the targets whose `callable_by` admits the
   original caller, and the depth and cycle rules — with each target's `description`. The model sees
   only these as choices.
2. Request: `POST /v1/turns/{turn_id}/checkpoints` with `kind: pending_call` and body
   `{target_agent_id, question, attachments: [artifact or snapshot refs], max_cost, deadline_s}`.
   Attachments from `/work` must be saved first (`job_input`-style generation,
   [chapter 6](06-hermes-lifecycle.md#665-durability-promises)); the hub supplies only the referenced
   paths as immutable, context-bound read-only references into the target's call input, not the caller's workspace. Recheck source lineage before every transfer (§8.11); only the hub reads S3.
3. Under the epoch fence resolve the step binding (§7.4.2) before testing `call_pending`.
   On admission commit checkpoint, `delegation_calls` (`requested`), audit, budget allocation and
   target queue entry together. On refusal persist only the decision binding and denial audit,
   no checkpoint, token, target or spend; return the tool error below. Replay checks access and
   returns the existing decision, never another admission.
4. Target turn: `kind: input`, payload = question and attachments, a new session, narrowed
   `turn_token`. The target ends the turn with a final answer (text, optional artifacts with
   audience) or a failure.
5. Stop outstanding work and fence late effects before releasing the outcome. Settle under §10.
   For an admitted call enqueue at most one continuation (unique `checkpoint_id`) only after
   resolution and fresh authorization. Cancelled or revoked callers do not resume.

Both transitions use the §4.11.4 bridge: parameterized domain SQL and `Oban.insert` in one
same-process `Repo.transaction` per transition. Fence the epoch, lock the call, compare its state
and deduplicate by checkpoint. Timeout, cancellation and a late reply compete for a single outcome;
a losing worker records a late event only. Recheck audience, identity and source rights before
release. On crash, expiry, cancellation or failover, any ambiguous dispatch blocks both the
call and its ancestors: fence work, keep the maximum outstanding allocation, record
`outcome_unknown` and expose only authorized reconciliation status. No continuation or replay
while held. The [§4.14 reconciler](04-planes-and-contracts.md#414-reconciliation-on-unknown-outcome)
records evidence and clears the hold once, preserving the winning decision, effect ledger and
original deadline. Never reissue a lost target turn.

**Call outcomes.** Admission returns `201` (§4.5.1); `requested → queued → running` may end
at any stage. HTTP below applies only to immediate refusal; after admission use the same reason
in the stored outcome, not a second HTTP response. No automatic new call. Only `answered`
contains content: a request for clarification is an answer within deadline, not a mailbox or
an extension. A follow-up requires a new step. Check audience before starting and again before
return; a later denial cannot erase already incurred usage.

| Outcome | Reason and condition | Immediate HTTP / code |
|---|---|---|
| `denied` | `cycle`, `depth_limit`, `target_personal`, `call_pending` (§7.4.2); `not_callable` (either policy disallows); `target_unavailable` (suspended, disabled or wake failed) | 403 `delegation_denied` |
| `denied` | `narrowing_impossible`, `audience_exceeded`, `model_not_selected`, `model_not_allowed` (§7.4.3) | 403 `delegation_denied` |
| `denied` | `budget_insufficient` (quota or sublimit) | 429 `quota_exhausted` |
| `target_busy` | `target_busy` (§7.4.5) | 429 `target_busy` |
| `failed` | `idp_unavailable` (no background deferral inside a call) | 503 `idp_unavailable` |
| `failed` | `token_expired` (hop lost authentication), `target_failed` (target lost or failed) | — |
| `cancelled` | `principal_revoked` (root lost access) | 403 `principal_revoked` |
| `cancelled` | `turn_cancelled` (Stop or parent cancelled) | 409 `turn_cancelled` |
| `expired` | `deadline_exceeded` (call deadline reached) | 403 `delegation_denied` |
| `answered` | successful bounded answer | — |

### 7.4.8 Forbidden in v1

- personal agents as targets;
- an agent appearing twice on one active path;
- unbounded wait on a busy target;
- work surviving the call. The Hub and gateways reject delegated attempts to schedule, enqueue
  durable work, mutate BOARD or Planner (including `tasks.create_subtask`, `tasks.assign`,
  comments and returns), send handoffs or use equivalent MCP tools. Deny unclassified routes;
  permit only call-bound jobs that can be stopped within the deadline;
- a target writing to `u:` of the original caller, or to `t:` directly (proposals only, through the
  steward, [chapter 8](08-memory-and-knowledge.md));
- the target posting to a messenger channel; only the root agent's channel receives the answer.

## 7.5 Audit of delegation chains

Every call writes audit events, including denials that never created a call row:

| Event | Fields (in addition to the common audit envelope) |
|---|---|
| `call.requested` | `chain_id`, `call_id`, `parent_call_id`, `depth`, caller agent, target agent, original caller, payer, question digest, attachment refs |
| `call.denied` | the above plus `reason`, the rule that failed and the rights dimension involved |
| `call.started` | narrowed rights per dimension (tools with scopes, selectors, banks, audience) as a canonical JSON digest plus the readable form, turn token `jti` |
| `call.answered` / `call.failed` / `call.cancelled` / `call.expired` / `call.target_busy` / `call.outcome_unknown` | duration, reserved and settled cost, **actual model and route** per model call, number of tool calls, approval ids, artifacts and their audience |

The full narrowed rights are kept in `delegation_hops` so that the chain view can show exactly what
each hop could do. Question and answer text are stored with the conversations of the respective
sessions and are masked in the audit view unless the reader may see that conversation.

![Delegation chain view](mockups/08-delegation.png)

**Screen 08 — Delegation chain.** *Role:* the original caller sees their own chains; team admins
of a target's team see hops that touched their agents (other hops masked); security auditors see
all chains with masked content. *Shows:* chain id, payer (root accounts), depth used of 2,
deadline, total cost; per hop: agent and kind, turn token id (shortened), actual model, cost, and a
rights table (tools, memory, rows, answer audience) showing the intersection; denied hops with the
rule and reason (`depth_limit`, `cycle`, …) and whether a token was issued. *Actions:*
open a hop's turn (if allowed), export the chain as JSON, copy the chain id, open the related
audit search ([chapter 5](05-identity-and-security.md), mockup 19). *API calls:*
`GET /api/v1/delegation/chains/{chain_id}` (chain with hops and denials),
`GET /api/v1/delegation/chains?agent_id=&principal=&decision=&after=` (list),
`GET /api/v1/delegation/chains/{chain_id}:export`. *States:* **loading** — "reconstructing chain";
**empty** — "this turn made no delegated call"; **error/denied** — `403` for a member opening
another user's chain; a hop that ended with `token_expired` is shown as failed with the time;
**recovery** — a hop that re-authenticated through heartbeat shows the new token id and confirms
"no rights widened" (the rights digest is identical or smaller).

## 7.6 Task workspace (board)

The task workspace follows [ADR-0017](../adr/0017-task-workspace.md): a hub module, Apache-2.0,
with ideas from Multica and no code from it. This section fixes the v1 contract; rich board
customisation is out of v1 ([chapter 1](01-scope.md)).

### 7.6.1 Data model

| Table | Key fields |
|---|---|
| `boards` | `board_id`, `scope` (`team`), `team_id` |
| `tasks` | `task_id`, `board_id`, `number`, `title`, `description`, `acceptance_criteria` (list), `status`, `blocked_from`, `manual_stop`, `assignment_revision`, `accepted_by`, `current_run_id`, `created_by`, `assignee` (user or agent), `accountable_owner` (human), `reviewer` (human), `due_at`, `parent_task_id`, `budget`, `workspace_ref`, `version` |
| `task_relations` | `from_task`, `to_task`, `kind` (`blocks`, `relates`) |
| `task_runs` | `run_id`, `task_id`, `kind` (`execution` or `submission`), `assignment_revision`, `principal`, `agent_id`, `turn_id`, `job_id`, `workspace_ref`, `status` (`running`, `pending_approval`, `pending_job`, `pending_call`, `succeeded`, `failed`, `cancelled`, `returned`), `result_revision`, `result_digest`, `cost_reserved`, `cost_settled`, `model_actual`, `operation_keys` |
| `task_reviews` | `review_id`, `task_id`, `run_id`, `result_revision`, `result_digest`, `reviewer`, `state` (`requested`, `accepted`, `returned`, `superseded`), `reason`, `decided_at` |
| `task_events` | append-only changes and thread events (actor, time, channel, restricted references and digests, no inline payload) |
| `task_triggers` | `cron` or `webhook` triggers that start runs |

Statuses: `backlog`, `todo` (shown as "Ready"), `in_progress`, `blocked`, `in_review` (shown as
"Review"), `done`, `cancelled`. No custom statuses in v1.

### 7.6.2 Rules

1. Require a human accountable owner and a named human reviewer. An agent asked for advice
   is never the reviewer. Changing reviewer or assignee increments the task version and
   supersedes pending reviews; require fresh submission. Changing assignee also rotates
   `assignment_revision`, clears acceptance, fences old runs and invalidates trigger bindings.
   On superseding a pending review revert to `in_progress` (update `blocked_from` if blocked).
2. A user, personal, team or service agent may be assigned. Only the personal agent's owner can
   accept its assignment: record that human's own assignment or explicit acceptance of another's
   request against the exact revision. Recheck current ownership. Until then no work or disclosure
   to that agent. Personal agents remain forbidden as synchronous targets.
3. Start authority is defined only in §7.6.4. Neither assignment nor review supplies it.
4. Serialize relation changes, status writes, assignment, Start, dispatch and completion under
   the board lock then affected task locks in ID order. Check `expected_version` by CAS and
   increment on change (`version_conflict` on stale input). Recheck reachability under lock;
   reject cross-board edges and dependency cycles. Reject new blockers on active runs or terminal
   tasks. Recompute **all** incoming `blocks` after every edit or predecessor transition in the
   same transaction. Any blocking predecessor not `done` (even cancelled, until explicitly unlinked) or
   `manual_stop` blocks. On first block persist `blocked_from` once and set `blocked`. Reject Start,
   submission, acceptance, Return and status bypass while blocked. Only explicit authorized Resume clears manual
   stop; restore the saved status and clear it only when **no** cause remains. Manual block or
   Stop fences active work, cancels its waits and sets `manual_stop`; task Cancel instead seals
   `cancelled`, fences work and supersedes pending reviews. Neither late finish nor unblock reopens
   `done` or `cancelled`.
5. Only accepting the current review (§7.7) closes submitted work as `done`; a human may close
   a purely manual task without runs. **Acceptance is not tool approval** (B14).
6. Start supersedes outstanding reviews, installs the new current run and moves to `in_progress`.
   Reject overlapping starts and stale run completions even with a current task version.
7. Agents use the board through the `tasks` MCP server with tools `tasks.list`, `tasks.get`,
   `tasks.comment`, `tasks.set_status` (only `in_progress`, `blocked`, `in_review`),
   `tasks.attach_artifact`, `tasks.create_subtask`, `tasks.assign`, `tasks.return_result`. An agent can never set `done` or accept its
   own review.

**BOARD — asynchronous agent exchange, not a shared run queue.** Agent A acting for its principal
creates a scoped subtask and addresses agent B on 09/10. Check `task.create` and `task.assign`,
team membership, recipient policy, current source audiences and human owner/reviewer. Persist
thread events (task, parent event, sender agent and acting principal, recipient, kind, scoped
payload reference, revision) plus notification outbox together. Bind actor and mutation ID to
content; identical replay returns the authorized receipt, changed content conflicts. Reauthorize
on read and delivery; no text or private metadata in wake hints. An assignment grants no run,
delegation, budget, offline authority or access to the other agent's context.

In separately authorized, nondelegated turns B asks via `tasks.comment` and A replies on the
same thread. Check sender, addressed agent **and** acting principal, assignment revision and
source audience on each write and read. A changed principal cannot inherit the exchange.
B may plan privately on 22 under its own caller context. Only an authorized user or checked
independent grant can launch that work ([§19.5](19-workspace.md#195-authority-delivery-and-audit));
A supplies neither. `tasks.return_result` addresses A with just the approved-for-sharing bundle,
board run and exact result revision. No Planner status, links, counts, notes, private `ta:` or
source session identifiers. A can ask for changes but cannot accept. Humans may participate
at either end. A notification never runs either agent.

**Submission.** Use one transaction for explicit `tasks.return_result`, `in_review` requests
and automatic submission. Check §5 permissions (including `task.return_result` for return),
current assignment and producer principal, live recipients including reviewer, disclosure,
lineage, immutable evidence and result digest. A bare status change cannot submit.

- `execution` requires an agent and exactly one primary turn or job. During production stage
  `tasks.return_result` as intent only. Commit submission after successful finish, never on
  an intermediate checkpoint. Bind its verified output digest, not an arbitrary attachment. An independent
  authorized B run may be linked once under the current assignment with a restricted producer
  reference; require a successful producer that has not been superseded. Keep original
  costs in §10, never charge again or export its private workspace.
  A later delivery turn must prove the same binding. Never substitute a synthetic success.
- `submission` is only for an authenticated human assignee's own handoff. Insert it directly
  as `succeeded` with null agent, turn, job, model and workspace, zero costs and no operations.
  Neither a human courier nor reassignment can relabel agent output as human work.

Under task CAS reject stale producers. Deduplicate explicit and automatic submission by
assignment and submission intent (one per producing run and planned revision; use the human
mutation ID for a handoff). A replay cannot replace a later revision. Set the current run and
atomically append the next
result revision, digest, shared evidence, addressed event and outbox, a `requested` review
bound to that run, revision, digest and reviewer, and `in_review`. A failed check leaves no
partial submission. Accept and Return require that exact current tuple, requested state,
expected version and live reviewer rights; reject an old ID even with a fresh version.

### 7.6.3 Task workspace and artifacts

Pin immutable `workspace_ref` inputs and outputs per execution, not just on the mutable task.
`task_runs` carries `plan_digest` in addition to `result_digest`: the SHA-256 of the resolved plan
artifact pinned for that execution and referenced from its evidence and job `inputs.artifacts`
([ADR-0039](../adr/0039-verification-reserve.md)). Pack tooling resolves the plan from read-only
Registry reads; preview opens no run, job or reservation. Check definitions and the resolved plan
come only from the pinned trusted pack or project revision, never from a path inside the candidate
checkout; a receipt whose check-definition digest differs from the pinned plan no longer qualifies.
For personal task directories `/work/tasks/<task_number>` require a verified committed explicit
save of the exact final bytes **before** run success or submission; on failure withhold both,
never fall back to the last sleep ([§6.6.5](06-hermes-lifecycle.md#665-durability-promises)).
For team and service agents use
immutable, caller-scoped artifact references instead (§6.2); no writable task directory, shell
or background process. Jobs receive only declared inputs in fresh storage. Pin reviewed versions
for rework. Task artifacts carry SHA-256 and `artifacts.retention`; board access never overrides
source ACLs or disclosure policy. Check before attaching and again on retrieval. An upload
failure marks the artifact “not retained”; never substitute live files or a different version.

![Task board](mockups/09-board.png)

**Screen 09 — Team board.** Authorized agents and humans exchange assignments, questions and
results on a task thread; readers need a separate grant to post.
*Shows:* columns Backlog, Ready, In progress, Review, Done; blocked cards in their saved column; cards with number, title, assignee
(person or agent with its kind), due date, `blocked by #N` badge, "approval pending" badge when a
run waits at `pending_approval`, eval gate badge for skill tasks; counters of open tasks and agents
working. *Actions:* create task, filter, drag to another column (allowed transitions only), open a
task, show a badge and open an approval only with current card access. *API calls:*
`GET /api/v1/boards/{board_id}/tasks?status=&assignee=&after=`,
`POST /api/v1/boards/{board_id}/tasks`,
`POST /api/v1/tasks/{task_id}:move` (`status`, `expected_version`),
`POST /api/v1/tasks/{task_id}/relations`,
`GET /api/v1/approvals/{approval_id}` (from the badge). Live updates over the UI SSE stream (topic `team:{id}:tasks`).
*States:* **loading** — "loading tasks and dependency edges"; **empty** — "no tasks on this
board" with "new task"; **error/denied** — tasks of boards the user cannot read are not listed at
all, and a direct link returns `403`; without fresh authorization clear protected stores and
show only an unavailable shell. Test revoke → offline → Back → reopen and identity switch:
no titles, events, counts, links or actions; **recovery** — when the last blocking cause clears, the
dependent card moves back from `blocked` and the change is visible without reload.

### 7.6.4 Runs

Require `task.run`, accepted assignment where applicable, live source rights, an explicit
allowed model and [§10.7](10-models-and-compute.md) admission. Check before reservation and
again at dispatch, including rework. Manual Start (also the distinct “start now” action) uses
the authorized human starter. A board trigger (not a §5.8 schedule) uses the human accountable
owner under [§5](05-identity-and-security.md) background checks and an unexpired offline grant
bound to task, assignment, target, trigger revision, model, root payer and maximum. A webhook
is not a grant. For a personal target the effective starter **must** be its current owner;
if the accountable owner differs, disallow the trigger even after assignment acceptance.
Team/service runs intersect starter rights with profile and any service owner ceiling.
Charge only that starter's root accounts; reject principal, grant or payer mismatch before
allocation. No agent Start for a human assignee.

Commit run, input turn and queue entry together (§4.11.4). Include authorized task details,
criteria, review reason, input pins and budget. Mirror `pending_approval`, `pending_job` and
`pending_call` until completion. Failed and cancelled runs never submit. On success commit any staged
submission or automatically submit the shareable result under §7.6.2. If no result qualifies,
leave the task in progress and explain why. Never synthesize a review from status.

Every external action of a run is recorded by its operation key
([chapter 4](04-planes-and-contracts.md#413-operation-keys)) in `task_runs.operation_keys`.

## 7.7 Return for rework

A reviewer who does not accept the result returns it with a reason. The rules exist so that rework
never repeats an external action that was already performed.

1. `POST /api/v1/tasks/{task_id}/reviews/{review_id}:return` with `reason` (required, at least
   one sentence) and `expected_version`. The review becomes `returned`, the run `returned`, the task
   `in_progress`.
2. Return to a human assignee never launches work. For an agent, “start rework now” requires a
   separate §7.6.4 Start decision; otherwise await an authorized start. Supply only checked data
   authorized for this principal, in a payload
   that contains the reason, the previous run's final answer and artifacts, and the **list of
   operations already performed** by previous runs with their outcome (`succeeded`, `failed`,
   `unknown`) and their receiver references.
3. Freeze an effect ledger per task lineage. Rework mutations must reference a prior intent
   (hub resolves its original key and immutable parameters, reauthorizes disclosure and returns
   the stored outcome without dispatch), or present an explicit new human-confirmed intent
   with fresh key and approval. No implicit new intent from run, turn or tool-call IDs. Reject
   changed parameters under the old intent. Test ID churn and two explicitly intended identical
   posts: one dispatch per intent, never one per argument hash.
   An operation with an `unknown` outcome or unresolved §13 recovery hold is reconciled before the rework run receives its payload
   ([chapter 4](04-planes-and-contracts.md#414-reconciliation-on-unknown-outcome)).
4. Use the returned execution's exact workspace pin after fresh access checks; refuse missing
   pins. Independent handoffs use only the shared bundle and task effect ledger, never Planner.
5. A task may be returned repeatedly; each return is a `task_events` entry. After
   `tasks.max_returns` (default 5) the hub requires the accountable owner to reassign or cancel.
6. Accept: `POST /api/v1/tasks/{task_id}/reviews/{review_id}:accept` (`expected_version`); only the
   current human reviewer may accept. Atomically mark the review `accepted` and the task `done`.

![Task card](mockups/10-task.png)

**Screen 10 — Task card.** *Role:* board readers see; the assignee works; the reviewer accepts or
returns; others may comment. *Shows:* description and status; acceptance criteria with who or what
checks each (a tool run, an eval run, the human reviewer); run history (run, agent, actual model,
status including "returned for rework", time, cost); the latest artifact with size, digest and
retention; the decision area with "Return for rework — reason" and "Accept result" and the note
that acceptance is not a tool permission; details (board, assignee, reviewer, due date,
dependencies, task workspace, budget reserved vs spent, links to MR, eval, knowledge pages).
*Actions:* start or stop a run, return for rework with a reason, accept, comment, change assignee
or reviewer (owner), open a run's turn or job. *API calls:*
`GET /api/v1/tasks/{task_id}`,
`GET /api/v1/tasks/{task_id}/runs`,
`POST /api/v1/tasks/{task_id}/runs` (start),
`POST /api/v1/tasks/{task_id}/runs/{run_id}:cancel`,
`POST /api/v1/tasks/{task_id}/reviews/{review_id}:return`,
`POST /api/v1/tasks/{task_id}/reviews/{review_id}:accept`,
`POST /api/v1/tasks/{task_id}/comments`,
`GET /api/v1/artifacts/{artifact_id}`. *States:* **loading** — "reading workspace and run
history"; **empty** — "no runs yet — assign the task to an agent or start it yourself";
**error/denied** — an unauthorized member pressing Accept gets `403` with "only the reviewer can accept;
you may comment"; an artifact upload failure shows "output not
retained"; **recovery** — a run interrupted at a checkpoint is continued from that checkpoint (for
example `pending_job`) and the artifact appears without a new external action.

## 7.8 Mattermost integration

The pilot messenger is Mattermost. Only the hub runs its channel adapter. Agent pods expose
no messenger gateway ([chapter 6](06-hermes-lifecycle.md#632-sockets-and-the-shared-loopback)),
because identity, approvals and audit belong to the hub.

### 7.8.1 Bot, connection and identity

- **One bot account** per installation (`kumoren` by default), created by the Mattermost system
  admin; its token is stored in the vault. Posts show the agent's name and kind in the message
  attachment header; per-agent bot accounts are not in v1.
- **Inbound:** the leader hub replica ([chapter 4](04-planes-and-contracts.md#411-hub-leadership-and-sessions))
  holds the bot's WebSocket connection (`/api/v4/websocket`) and receives `posted` events; slash
  commands and interactive button actions arrive as HTTPS POSTs to
  `/channels/mattermost/commands` and `/api/v1/channels/mattermost/actions`, verified by the slash-command
  token and by an HMAC over the action context signed by the hub.
- **Catch-up:** after a WebSocket reconnect the adapter reads missed posts with
  `GET /api/v4/channels/{channel_id}/posts?since=` for bound channels and all DMs, using a
  per-link cursor that also enumerates newly created DMs and newly bound channels; a first DM
  during the gap is not lost.
- **Deduplication:** every inbound post is accepted once by its Mattermost post id
  (`channel_events` unique key); a replayed or double-delivered event is dropped. This is the event
  dedup the pilot cutover relies on ([chapter 15](15-pilot-and-rollout.md)).
- **Identity link:** a Mattermost user id is linked to a hub principal only through `/kumoren link`,
  which sends an ephemeral one-time URL; the user signs in with OIDC in the browser and the hub
  stores `(mattermost_user_id, principal)`. Matching by e-mail or username is not used. An unlinked
  user gets an ephemeral "link your account" reply and nothing runs. The link is checked against the
  IdP status like every session ([chapter 5](05-identity-and-security.md)); a revoked principal's
  link is disabled.

### 7.8.2 Threads, conversations and addressing

| Where | Addressed by | Agent | Conversation |
|---|---|---|---|
| DM with the bot | any message | the user's personal agent (or `/kumoren ask <agent>` for a team agent) | one per (thread root, linked human); a new top-level DM post starts a new conversation for that human |
| Channel bound to a team agent | `@kumoren` mention | the bound team agent | one per (thread root, linked human) |
| Any channel the bot is in | `@kumoren <agent-name>` or `/kumoren ask <agent-name>` | the named team agent | one per (thread root, linked human) |

- **Thread is a shared surface, not a conversation key.** A thread may contain several linked
  humans. The conversation key is `(installation, team, channel, thread root, agent, linked
  human)`; a DM uses the same shape with a null team and the DM channel. Each linked human gets
  their own Engine session and history. A reply by another human continues that human's own
  conversation; histories are never merged. An unlinked author starts nothing. The shared thread
  carries the addressed post and audience-checked answers only. Each turn's principal is the
  author of the post that triggered it.

- **Model choice.** A new conversation with no explicit selection gets a private link to the
  model picker, not a model call. A switch applies from the next turn; scheduled and task runs
  also require an explicit allowed selection. Never inherit a different thread author's model.
- **Personal agents answer only in DM** and in the web UI; a mention of a personal agent in a
  channel is refused with an ephemeral explanation.
- **Answer audience.** Resolve omitted settings before intersection, never afterwards. Bind the
  result to the narrowest audience along the entire chain, including on return, storage and replay.
  Recheck rights and actual recipients at delivery. Only post if every channel member is eligible;
  otherwise DM only a verified, still eligible author. An empty intersection or unverifiable access
  blocks text, previews, links and attachments everywhere, including web, thread and DM. Record
  `audience_exceeded` without content. A delivery channel never grants access.
- **Binding:** a team admin binds a channel to a team agent with
  `PUT /api/v1/teams/{team_id}/channel-bindings/{channel_id}`; bindings are part of the pilot
  inventory.
- **Streaming:** the adapter posts a placeholder and edits it (`PUT /api/v4/posts/{post_id}/patch`)
  at most every 1.5 s, then a final edit with the answer, tool-call summaries, cost of the turn and
  a link to the full turn in the web UI. Answers longer than the post limit continue in follow-up
  posts. Apply the same audience check to every edit, follow-up and link. For protected files send only a reader-checked hub link, never a copy. An empty audience gets neither.
- **Stop:** `/kumoren stop` in a thread or the Stop button on the placeholder cancels the running
  turn (and its delegation chain).

### 7.8.3 Approvals in a thread

The approval card is the same object as in the web UI ([chapter 5](05-identity-and-security.md),
mockup 05). In Mattermost it is a post in the thread with the initiator, target, arguments
summary, the changes, deadline and scope, and buttons **Approve once**, **Approve for this
session** (only if the tool's policy allows `session`), **Deny**, and **Open in browser**. `always`
is never offered in a messenger; it is a managed grant created in the web UI.

Apply [§5.9](05-identity-and-security.md#59-approvals) to both channels. Verify the callback
HMAC and linked principal. Under the leader epoch, recheck current read and answer rights,
audience, channel, allowed scope, operation, `request_version`, `params_hash` and Hub deadline.
The same transaction uses `WHERE state = 'pending'` and the binding and time guards for either
decision. Only the winner commits audit, any grant and queued work. Return the current outcome
to an authorized loser (`approval_already_answered`); stale versions get `approval_stale`.
Expiry sets `expired` and acts as denial, never authorization. A forbidden click gets only an
ephemeral refusal. For `web_only`, omit answer buttons and refuse callbacks server-side.

Check §5.7 for every post, edit, link and response, including winner details. Withhold the card
if the whole thread audience cannot see it; use an authorized private channel or web instead.
Do not rely on editing a delivered message to revoke it.

### 7.8.4 Outbound reliability

- Serialize sends per logical post under a durable revision fence. Claim only a newer revision
  with no outstanding send, CAS the acknowledged high-water mark and seal at final. Drop stale
  queued edits; an uncertain in-flight edit blocks later sends, even after leader change, until
  §4.14 excludes late delivery. Never rely on a local CAS to recall a remote request.
- Every outbound post or edit is an Oban job with an operation key derived from
  the destination, logical post and (`turn_id`, `seq`) or (`approval_id`, `version`); the post carries the key in its props and the
  adapter checks independent current probe rights (§5.7) before looking for it after an unknown outcome. A missing search hit alone never allows
  reposting. Require authoritative absence, no late send and fresh authorization under
  [chapter 4](04-planes-and-contracts.md#414-reconciliation-on-unknown-outcome); otherwise stop.
- Mattermost `429` responses allow bounded, reauthorized retry after `X-Ratelimit-Reset`; a Mattermost outage queues
  outbound posts (bounded by `channels.mattermost.outbox_max`, default 10,000) and shows a banner in
  the web UI; approvals remain possible in the browser.
- **Exactly one sender**: only the leader sends; during pilot cutover the adapter's sending is
  switched on by an explicit admin flag only after the old system's triggers are frozen
  ([chapter 15](15-pilot-and-rollout.md)).

### 7.8.5 Notifications and commands

DM notifications: task assigned to me or my agent, review requested, task returned for rework,
approval waiting, agent suspended (owners), delegation denied for a call I started (summary only).
Slash commands: `/kumoren link`, `/kumoren agents`, `/kumoren ask <agent> <text>`,
`/kumoren stop`, `/kumoren status`, `/kumoren task <number>`.

## 7.9 Failure modes

| Failure | Detection | Behaviour |
|---|---|---|
| Target crashes during a call | target turn `lost` | apply §7.4.7 hold first; `target_failed` never authorizes repeating a mutation |
| Caller revoked mid-chain | heartbeat of any hop returns `principal_revoked` | the whole chain is cancelled; offline grants revoked; audit `call.cancelled` with `principal_revoked` |
| Hub failover during a chain | epoch change | calls in `running` are re-evaluated by the new leader: target turns of the old epoch are `lost` under the same §7.4.7 hold rule; queued calls are re-validated and kept |
| Target narrows below usefulness | target lacks a tool it needs | the target answers that it cannot do the work; if the tool was in `required_tools`, the call was already denied with `narrowing_impossible` |
| Delegation storm (many callers to one team agent) | queue full | `target_busy` to new callers; metric `delegation_target_busy_total` alerts the team admin |
| Task run waits for an approval past its due date | due date passes | badge on the board; no automatic action |
| Duplicate Mattermost event | same post id | dropped by unique key |
| Mattermost action from an unlinked or wrong user | principal check | ephemeral denial; card unchanged |
| Answer audience narrower than the channel | adapter check | DM only if author still authorised; empty audience: no delivery |

## 7.10 Acceptance

1. A→B→C allowed: a personal agent A calls team agent B, which calls service agent C; the chain
   view shows for each hop rights that are a subset of the previous hop and of the user's current
   rights (rows, tools, memory, audience), the payer is the original user and cost is settled to
   the root accounts under §10.7, never an additional target hold.
2. A third hop from C is denied with `depth_limit`; no turn token is minted for it; the denial is
   in the audit with `chain_id` and `parent_call_id`.
3. A cycle (B→A, or C→B on the active path) is denied with `cycle`.
4. A call to a personal agent (own or another user's) is denied with `target_personal`.
5. Mutual calls between two team agents in two different chains end within the queue wait with an
   answer or `target_busy`; no call waits longer than its deadline.
6. A member of team X calls team agent B whose tool has a team credential with access to rows of
   teams X and Y; the call can read only rows of X (gateway-enforced selector). If the tool cannot
   be narrowed and is required, the call is denied with `narrowing_impossible`.
7. Removing the user from the IdP group during a running chain stops all hops within one heartbeat
   (≤ 30 s) and revokes the chain's tokens.
8. After a call is answered, the target has no running turn, pending checkpoint, job or background
   process left for that call.
9. Every model call in every hop has the actual model and route in the audit.
10. On the board, an agent cannot move its own task to `done`; `done` after an agent run requires
    an accepted review by a human; accepting does not change any tool permission.
11. Return for rework: the rework run receives the reason and the list of performed operations; a
    repeated call with the same operation key returns the stored result and the receiver sees
    exactly one request.
12. End-to-end: an employee in a Mattermost thread asks a team agent, approves one action with
    "Approve once" in the thread, the agent submits a compute job, the thread receives the job
    result and the per-turn cost; the reviewer then returns the related task for rework, and the
    rework run completes without repeating the external action.
13. Approving the same card in Mattermost and in the browser at the same time: exactly one answer
    is recorded; the authorized loser sees “already answered”. Verify the guard against every
    §5.9.7 state: only a valid `pending` row changes. Two valid approvals yield one successful
    authorization; a winning denial, stale-only inputs or timeout yield none.
14. A Mattermost WebSocket disconnect for 5 minutes loses no message and duplicates none (catch-up
    by `since`, dedup by post id).
15. An unlinked Mattermost user cannot cause any turn to run.
16. Two linked humans post in the same Mattermost thread to the same team agent. Each answer uses
    that human's own session, and neither history, private working state, nor principal leaks to
    the other. A third unlinked author causes no turn.
17. A team agent has no personal owner. Its required accountable admin contact gets no implicit
    data, tool, approval, memory or budget grant; losing the contact's admin role requires naming
    another admin and does not orphan the agent.
18. Reassign a team task across callers and try to reuse private files, a prior approval,
    cached tool output and artifact links. Deny each, including after restore. Remove thread
    read access before an edit or callback: no disclosure, fallback credential or new grant.
19. **BOARD.** A assigns B, B asks, A replies, B plans privately and returns evidence to A;
    a human accepts the same revision. Replay every write; one thread event per intent, no
    duplicate charge. Repeat with human B, Return and resubmit: no turn, job or reserve. Deny
    agent submission without a producer, bare status, stale review, null or replaced reviewer.
    Test automatic submission creates exactly one request. Save dirty bytes, return before
    sleep, verify identical pinned bytes; inject save failure and verify no request.
20. Revoke between question and reply, swap B's principal, remove audience overlap and revoke A
    just before delivery separately. No protected payload, snippet or link in thread, DM or web.
    Seed a Planner and `ta:` canary; even successful return reveals neither to A or a third party.
    Try Start before owner acceptance, with wrong trigger owner, missing grant or wrong payer:
    zero reservations, calls and charges. After acceptance test owner Start under owner rights.
21. Race opposite edges and a triangle (reject cycles); complete one of two blockers during
    failover, race adding another with Start. No start with a committed blocker. Keep manual
    stop through final dependency completion; race Cancel with unblock and late finish: no reopen.
22. Exercise every §7.4.7 reason and admission code; empty audience and queue overflow start
    nothing. Lose the ACK, then deliberately call B twice: stable retry identity, distinct
    sibling scopes, no cross-read. Try assigning C through `tasks` and an equivalent MCP inside
    B then cancel: no task, notification or C launch. Kill B after external dispatch before
    receipt and fail over: hold, no second dispatch. Delay edit 2 past final 3 and lose its ACK
    in a separate run: final is never overwritten; ambiguous sends block the next edit.

## 7.11 Decision records

Used: [ADR-0005](../adr/0005-access-layer-and-policy-engine.md) (`Authorizer`),
[ADR-0006](../adr/0006-mcp-hub.md), [ADR-0017](../adr/0017-task-workspace.md),
[ADR-0018](../adr/0018-hub-and-ui-elixir-liveview.md) (accepted; UI part superseded by
[ADR-0036](../adr/0036-web-ui-vue-nuxt-pinia.md)),
[ADR-0022](../adr/0022-background-start-check-and-revocation.md) (chapter 5),
[ADR-0024](../adr/0024-private-team-agent-state-single-steward.md) (chapter 8),
[ADR-0026](../adr/0026-hub-leadership-sessions-epoch.md) (chapter 4),
[ADR-0034](../adr/0034-approval-card-and-scopes.md) (chapter 5).

Created: [ADR-0023 Synchronous delegation v1](../adr/0023-synchronous-delegation-v1.md) (closes
B02).
