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
exactly one outcome delivered back to A within a deadline. It is synchronous in the sense that
matters for safety:

- the caller's tool call does not complete until the outcome arrives; the caller's Engine session
  does nothing else in the meantime;
- the target works only inside the call: when the outcome is delivered (answer, denial, error,
  expiry or cancellation), the target's turn for this call has ended and nothing it started
  continues;
- no callback, subscription or later message from the target to the caller exists.

Mechanically the wait does not hold a pod or a token. The caller's tool call `ask_agent` makes
the Engine create a `pending_call` checkpoint (`POST /v1/turns/{turn_id}/checkpoints`,
[chapter 4](04-planes-and-contracts.md#451-endpoints)); the caller's turn ends `paused`; the
outcome is delivered as the tool result in a continuation turn
([chapter 6](06-hermes-lifecycle.md#67-resume-api)). Calls that finish quickly usually find the
caller still awake; the user sees one continuous answer with a "waiting for ml-review" block.

### 7.4.2 Chain, depth and identifiers

| Term | Definition |
|---|---|
| chain | all calls that descend from one root turn; `chain_id` (`chn_…`) is minted at the first call |
| root | the turn that made the first call; depth 0 |
| call | one edge; `call_id` (`cal_…`), `parent_call_id` (null for the first edge), `depth` = depth of the caller + 1 |
| original caller | root human, checked service principal or checked team grant; immutable account binding per §10.7, never the current grant issuer |

Limits fixed for v1 (constants, not settings):

- `depth ≤ 2`: root (0) → B (1) → C (2). A call from C is denied with `depth_limit`.
- **No agent twice in a chain.** A call to an agent already in the chain (including the root
  agent) is denied with `cycle`. This makes A→B→A and every longer cycle impossible.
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
| Memory | banks and operations (`read`, `retain`, `propose`) | intersection; the target additionally gets a fresh, empty `ta:` scope keyed by (`target`, `chain_id`, original caller), with no inherited facts and no read of any parent or other caller's `ta:`; nothing else private | bank removed |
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
- **Approvals inside a hop.** Nonhuman roots cannot answer approval cards. Without applicable managed authority, deny an action requiring human consent; never impersonate the issuer or owner. For human roots: A mutating tool call in B or C that needs approval creates an
  approval card addressed to the original caller (the human whose rights are used), showing the
  full chain. The approval deadline is capped by the call deadline.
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
| Budget | the root call carries a total budget (`max_cost`, default the target's `max_cost_per_call`); each child receives at most what remains; reservations are made against the payer ([chapter 10](10-models-and-compute.md)) |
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
3. The hub, in one transaction: checks epoch and permission, evaluates every rule of 7.4.2–7.4.6,
   writes the checkpoint, `delegation_calls` (state `requested`) and the audit record, reserves budget, and
   enqueues the target turn. A denial returns `403 delegation_denied` with a reason code, writes an
   audit record, and creates no checkpoint; the Engine receives the denial as the tool result.
4. Target turn: `kind: input`, payload = question and attachments, a new session, narrowed
   `turn_token`. The target ends the turn with a final answer (text, optional artifacts with
   audience) or a failure.
5. Outcome: the hub writes the outcome, settles known usage (hold the maximum for unknown usage, §10), cancels anything the target left
   pending (checkpoints, jobs, background processes), and only after resolution and fresh authorization enqueues one continuation for the
   caller's checkpoint (unique on `checkpoint_id`).

Both transitions use the §4.11.4 bridge: parameterized domain SQL and `Oban.insert` in one
same-process `Repo.transaction` per transition. Fence the epoch, lock the call, compare its state
and deduplicate by checkpoint. Timeout, cancellation and a late reply compete for a single outcome;
a losing worker records a late event only. Recheck audience, identity and source rights before
release. A target cannot continue acting while an ambiguous effect awaits §4.14 reconciliation;
stop the target, report the unresolved status without claiming absence and prohibit replay.

Call states: `requested → queued → running → answered | failed | denied | cancelled | expired |
target_busy`. Only `answered` carries content; every other state carries a reason code.

| Reason code | When |
|---|---|
| `target_personal` | target is a personal agent |
| `depth_limit` | the call would be depth 3 |
| `cycle` | target already in the chain |
| `not_callable` | target's `callable_by` does not admit the original caller, or the caller agent's `may_call` lacks the target |
| `narrowing_impossible` | a required tool or data scope cannot be narrowed |
| `model_not_allowed` | selected model not allowed for both |
| `budget_insufficient` | remaining chain budget below the target's minimum or the payer's quota exhausted |
| `principal_revoked` | the original caller lost access during the chain |
| `call_pending` | the caller turn already has an outstanding call |
| `target_busy` | 7.4.5 |
| `target_unavailable` | target suspended, disabled or `wake_failed` |
| `deadline_exceeded` | call deadline passed |

### 7.4.8 Forbidden in v1

- personal agents as targets;
- an agent appearing twice in a chain;
- unbounded wait on a busy target;
- background continuations beyond the call (a target cannot schedule, submit a job that outlives
  the deadline, or keep a background process after its answer);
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
| `call.answered` / `call.failed` / `call.cancelled` / `call.expired` | duration, reserved and settled cost, **actual model and route** per model call, number of tool calls, approval ids, artifacts and their audience |

The full narrowed rights are kept in `delegation_hops` so that the chain view can show exactly what
each hop could do. Question and answer text are stored with the conversations of the respective
sessions and are masked in the audit view unless the reader may see that conversation.

![Delegation chain view](mockups/08-delegation.png)

**Screen 08 — Delegation chain.** *Role:* the original caller sees their own chains; team admins
of a target's team see hops that touched their agents (other hops masked); security auditors see
all chains with masked content. *Shows:* chain id, payer (root accounts), depth used of 2,
deadline, total cost; per hop: agent and kind, turn token id (shortened), actual model, cost, and a
rights table (tools, memory, rows, answer audience) showing the intersection; denied hops with the
rule and reason (`depth_limit`, `cycle`, …) and the statement that no token was issued. *Actions:*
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
| `tasks` | `task_id`, `board_id`, `number`, `title`, `description`, `acceptance_criteria` (list), `status`, `created_by`, `assignee` (user or agent), `accountable_owner` (human), `reviewer` (human), `due_at`, `parent_task_id`, `budget`, `workspace_ref`, `version` |
| `task_relations` | `from_task`, `to_task`, `kind` (`blocks`, `relates`) |
| `task_runs` | `run_id`, `task_id`, `agent_id`, `principal`, `turn_id` or `job_id`, `status` (`running`, `pending_approval`, `pending_job`, `pending_call`, `succeeded`, `failed`, `cancelled`, `returned`), `result_revision`, `result_digest`, `cost_reserved`, `cost_settled`, `model_actual`, `operation_keys` |
| `task_reviews` | `review_id`, `task_id`, `run_id`, `result_revision`, `result_digest`, `reviewer`, `state` (`requested`, `accepted`, `returned`), `reason`, `decided_at` |
| `task_events` | append-only history (every change, who, when, from which channel) |
| `task_triggers` | `cron` or `webhook` triggers that start runs |

Statuses: `backlog`, `todo` (shown as "Ready"), `in_progress`, `blocked`, `in_review` (shown as
"Review"), `done`, `cancelled`. No custom statuses in v1.

### 7.6.2 Rules

1. The accountable owner and the reviewer are always humans. The assignee may be a user, a
   personal agent or a team or service agent.
2. A task is assigned to a **personal agent** only by that agent's owner; if someone else assigns
   it, the owner receives an assignment request and the run cannot start until the owner accepts.
   Runs of a personal agent always use the owner's rights. (Assignment is not delegation; the
   delegation ban on personal targets is not weakened.)
3. A run of a team or service agent uses the starter’s rights within the profile and any service owner ceiling. A run started by
   a board trigger (not a §5.8 schedule) uses the accountable owner's rights under an offline grant, after the background start
   check ([chapter 5](05-identity-and-security.md)); charge the human root accounts (§10.7).
4. Dependencies: a task with an open `blocks` predecessor is shown `blocked` and cannot start a
   run; when the predecessor reaches `done`, the dependent returns to its previous status.
   Serialize all dependency edits under the board row lock, reread reachability after lock
   acquisition, reject cross-board edges and cycles. Race opposite inserts and a triangle:
   at least one insert fails. Under the task lock, Start supersedes pending reviews and cannot
   reopen done. Accept/return require requested state, current reviewer, expected task version,
   current run and exact result revision. Reject stale finishes and review IDs even with fresh
   task version. Race Start, reassignment and Accept: only the current result can win.
5. When the last run came from an agent, `done` requires an `accepted` review by the reviewer.
   **Accepting is human acceptance of the result. It is not a tool permission and grants no right
   to any agent** (B14). Approvals of tool calls inside a run are separate cards.
6. Every status change uses `expected_version`; a concurrent change returns `version_conflict`.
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

B asks a question via `tasks.comment` in reply; A answers there. B may independently plan
steps on 22 under its own caller partition and launch only through §19 checks. Never sync status,
card IDs, counts or private notes back. Within a separately authorized B turn, `tasks.return_result`
checks disclosure and attaches a reviewed-for-sharing digest and evidence to the thread addressed
to A, requesting human review, not closing the task. A reads or asks for revision. Test this round
trip without a human courier, replay both writes, deny A access to B's Planner and revoke A before
notification (no result or snippet). Humans may participate throughout. Human acceptance remains
mandatory for agent work; a message is not a tool approval.

Every submission, including a later authorized turn or human handoff, binds an immutable shared
result to a run. Use the successful producing task run, or create a succeeded submission-only
run for an independent handoff (`agent_id` nullable for a human, no job or turn required, zero
new cost; never re-execute work). Under task version CAS, verify assignee, current audience and
lineage; atomically record the next result revision, digest, shared evidence, review request
and `in_review` event. A status change alone cannot produce a review: it must submit that same
payload. Automatic submission uses the same checks. Accept and return require the current
requested review, matching run, revision and digest, and live reviewer rights. Reject old
revisions even with a fresh task version. Rework on submission-only runs uses only the shared
bundle and task effect ledger, never a Planner workspace; human rework returns to the assignee
without launching an agent. Test both handoff types, replay and stale acceptance.

### 7.6.3 Task workspace and artifacts

`workspace_ref` pins the run inputs and outputs. Only personal agents may use a directory
`/work/tasks/<task_number>` saved by explicit generation at run end
([§6.6.5](06-hermes-lifecycle.md#665-durability-promises)). For team and service agents use
immutable, caller-scoped artifact references instead (§6.2); no writable task directory, shell
or background process. Jobs receive only declared inputs in fresh storage. Pin reviewed versions
for rework. Task artifacts carry SHA-256 and `artifacts.retention`; board access never overrides
source ACLs or disclosure policy. Check before attaching and again on retrieval. An upload
failure marks the artifact “not retained”; never substitute live files or a different version.

![Task board](mockups/09-board.png)

**Screen 09 — Team board.** Authorized agents and humans exchange assignments, questions and
results on a task thread; readers need a separate grant to post.
*Shows:* columns Backlog, Ready, In progress, Review, Done; cards with number, title, assignee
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
no titles, events, counts, links or actions; **recovery** — when a blocking task completes, the
dependent card moves back from `blocked` and the change is visible without reload.

### 7.6.4 Runs

A trigger needs an unexpired accountable-owner grant bound to task, target, model, payer,
maximum and trigger revision. Reauthorize at fire and dispatch; missing grant, model drift or
payer substitution must produce zero calls. A webhook is not a grant.

A run starts by assignment to an agent with "start now", by a manual Start, or by a trigger. The
hub creates a `task_run` and an input turn for the assignee with a payload containing the task
title, description, acceptance criteria, the latest review reason (if any), the task workspace
reference and the budget. The run follows the turn: `pending_approval`, `pending_job` and
`pending_call` mirror the turn's checkpoints. When the turn ends, the run is `succeeded` or
`failed`; the agent may set `in_review` itself through `tasks.set_status`, otherwise the hub sets
`in_review` when a run of an agent assignee succeeds and a reviewer is set.

Every external action of a run is recorded by its operation key
([chapter 4](04-planes-and-contracts.md#413-operation-keys)) in `task_runs.operation_keys`.

## 7.7 Return for rework

A reviewer who does not accept the result returns it with a reason. The rules exist so that rework
never repeats an external action that was already performed.

1. `POST /api/v1/tasks/{task_id}/reviews/{review_id}:return` with `reason` (required, at least
   one sentence) and `expected_version`. The review becomes `returned`, the run `returned`, the task
   `in_progress`.
2. Only after current run, input, audience and result checks pass, the hub starts a **rework run** (unless the reviewer unticks "start rework now") with a payload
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
4. For ordinary agent runs the rework run starts from the pinned workspace reference saved at the end of the returned run.
5. A task may be returned repeatedly; each return is a `task_events` entry. After
   `tasks.max_returns` (default 5) the hub requires the accountable owner to reassign or cancel.
6. Accept: `POST /api/v1/tasks/{task_id}/reviews/{review_id}:accept` (`expected_version`); only the
   reviewer (or the accountable owner if no reviewer is set) may accept. The task becomes `done`.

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

- Every outbound post or edit is an Oban job with an operation key derived from
  (`turn_id`, `seq`) or (`approval_id`, `version`); the post carries the key in its props and the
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
| Target crashes during a call | target turn `lost` | the call is `failed` with `target_failed`; no recovery turn is run for a delegated target turn; the caller gets the failure as the tool result |
| Caller revoked mid-chain | heartbeat of any hop returns `principal_revoked` | the whole chain is cancelled; offline grants revoked; audit `call.cancelled` with `principal_revoked` |
| Hub failover during a chain | epoch change | calls in `running` are re-evaluated by the new leader: target turns of the old epoch are `lost` → calls `failed`; queued calls are re-validated and kept |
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
   that user's quota only.
2. A third hop from C is denied with `depth_limit`; no turn token is minted for it; the denial is
   in the audit with `chain_id` and `parent_call_id`.
3. A cycle (B→A, or C→B) is denied with `cycle`.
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
