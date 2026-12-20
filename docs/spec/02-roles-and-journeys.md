# 2. Roles, user journeys, navigation, first result, failure, recovery, accessibility

Purpose. This chapter describes who uses Kumoren, what each role can and
cannot do, and how the main journeys run from the first sign-in to a first
useful answer, through failures, to recovery. It fixes the navigation of the
web UI and the behaviour of the first three screens (sign-in, home, chat) down
to API calls and states. Screens 04–24 are embedded in the chapters that own
their behaviour; this chapter links to them and carries the single matrix of
roles, screens, permissions, API operations and negative tests that review §4
asks for.

## 2.1 Roles

A role is a set of permissions checked by the `Authorizer`. Roles come from
IdP groups (teams and membership) and from hub assignments (team admin,
steward, service agent owner, platform admin). A person can hold several roles;
the UI shows the union, the `Authorizer` checks each action separately.

| Role | How it is obtained | Can | Cannot |
|---|---|---|---|
| Member | membership in an IdP group mapped to a Kumoren team | own a personal agent; chat; pick an allowed model; approve own agent's actions; call team and service agents of own teams; propose facts to the team; create and accept tasks; export and delete own data | read another member's personal bank, conversations or files; change team settings; publish team memory |
| Team admin | assigned in the hub by a platform admin or an existing team admin | manage team agents and service agents of the team, their profiles, tool grants and budget; pin the runtime image for the team; map IdP groups to the team | approve team memory unless also steward; read members' personal data; raise the team budget above the platform limit |
| Steward | assigned per team (one per team in v1) or per knowledge domain | approve, edit, reject or supersede proposals into the team's `t:` bank; publish organisation pages for a domain | write to `t:` without a proposal; read members' `u:` banks; read a team agent's private `ta:` state of other callers |
| Service agent owner | assigned as owner of a service agent | answer approvals for that agent's background work; rotate its credentials; suspend it | keep the agent running after own access is revoked (the agent is suspended until a new owner is assigned) |
| Platform admin | IdP group configured at install | install, upgrade, settings, model endpoints, runtime rollout, quotas, backups, restore drill | read message content or memory of others outside break-glass |
| Auditor | IdP group configured at install, read-only | search the audit trail by chain, actor and decision; export masked audit records | see unmasked arguments or content; change anything |
| Break-glass operator | security auditor with a time-boxed grant approved by a distinct break-glass approver (§5) | read a foreign bank or conversation for an incident | do so silently: every read is audited and the owner is notified ([chapter 5](05-identity-and-security.md)) |

Principals that are not people:

| Agent kind | Owner | Callable by | Notes |
|---|---|---|---|
| Personal agent | one member | only that member (web, Mattermost DM, schedules under an offline grant) | never a delegation target (owner decision 8) |
| Team agent | the team; administered by team admins | team members, and other agents through delegation | keeps private working state per caller context in `ta:`; shares only through proposals |
| Service agent | one assigned human owner | members of the teams it is granted to, delegation | suspended when its owner is revoked or disabled |

## 2.2 Building blocks named in this chapter

Provenance per [ADR-0035](../adr/0035-provenance-modes.md); full table in
[chapter 3](03-components.md#32-full-provenance-table).

- Vue — adopt — https://github.com/vuejs/core
- Nuxt — adopt — https://github.com/nuxt/nuxt
- Pinia — adopt — https://github.com/vuejs/pinia
- Nuxt UI — adopt — https://github.com/nuxt/ui
- OpenID Connect Core 1.0 — adopt — https://openid.net/specs/openid-connect-core-1_0.html
- Mattermost API — adopt — https://developers.mattermost.com/api-documentation/
- Hermes Agent (historical functional reference only) — idea — https://github.com/NousResearch/hermes-agent
- WCAG 2.2 — adopt — https://www.w3.org/TR/WCAG22/
- Screens, navigation, approval card, Mattermost adapter — own, no reference

## 2.3 Navigation

The web UI has one left navigation with three groups. Items a role cannot use
are hidden, not disabled; a direct link to a hidden screen returns the
"denied" state of that screen with the reason and whom to ask.

| Group | Item | Visible to | Embedded in |
|---|---|---|---|
| — | Home | everyone signed in | this chapter, 2.6 |
| — | Chat | members | this chapter, 2.7 |
| — | Agents | members (own and callable agents), team admins (team agents), platform admins (all, without content) | [chapter 6](06-hermes-lifecycle.md) (`06-agents`) |
| — | Tasks | members of the board's team | [chapter 7](07-team-agents-and-tasks.md) (`09-board`, `10-task`) |
| — | Agent Planner | members with private card access | [chapter 19](19-workspace.md) (`22-planner`) |
| — | Schedules | readers of agent schedules | [chapter 19](19-workspace.md) (`23-schedules`) |
| — | Workspace | authorized project or session readers | [chapter 19](19-workspace.md) (`24-workspace`) |
| — | Memory | members (own bank) | [chapter 8](08-memory-and-knowledge.md) (`13-memory`) |
| — | Knowledge | everyone who sees a domain | [chapter 8](08-memory-and-knowledge.md) (`15-knowledge`) |
| — | Skills | members (read), team admins (publish for team) | [chapter 9](09-registry-skills-mcp.md) (`16-skills`) |
| — | Connections | members (own MCP credentials) | [chapter 9](09-registry-skills-mcp.md) (`17-mcp`) |
| Team | Team settings | team admins; members read-only | [chapter 7](07-team-agents-and-tasks.md) (`07-team`) |
| Team | Steward queue | steward; named substitute only for the assigned version (§8.6.1) | [chapter 8](08-memory-and-knowledge.md) (`14-steward`) |
| Team | Quotas & cost | team admins; members see personal usage only | [chapter 10](10-models-and-compute.md) (`18-quotas`) |
| Admin | Install & settings | platform admins | [chapter 12](12-installation.md) (`20-admin-install`) |
| Admin | Runtime rollout | platform admins; team admins for their pin | [chapter 6](06-hermes-lifecycle.md) (`21-runtime-rollout`) |
| Admin | Audit | auditors, platform admins | [chapter 5](05-identity-and-security.md) (`19-audit`) |

Other screens reached from context, not from the navigation: model choice
(`04-model-select`, [chapter 10](10-models-and-compute.md)), approval card
(`05-approval`, [chapter 5](05-identity-and-security.md)), delegation chain
(`08-delegation`, [chapter 7](07-team-agents-and-tasks.md)), compute job
(`11-job`, [chapter 10](10-models-and-compute.md)), schedule detail and offline
grants (`12-schedules`, [chapter 5](05-identity-and-security.md)).

The header shows the current team context (`team / screen / object`), the
signed-in person with team and role, and a global banner area used for
connection state, unsaved files and model-busy messages. A person in several
teams switches context in the header; switching changes which team agents,
boards and budgets are shown, not the identity.

Mattermost is the second entry point. A member reaches the personal agent in a
direct message and a team agent in a team channel thread. Approval cards,
job results and task notifications arrive there with a link back to the
matching web screen. Mattermost never shows anything the web UI would deny to
the same person.

### 2.3.1 API naming used in this chapter

Screens call hub operations. The web UI (`kumoren-ui`, [chapter 17](17-web-ui.md))
calls them as HTTP endpoints under `/api/v1` and receives live updates over a
multiplexed SSE stream; the same endpoints serve the Mattermost adapter,
external clients with a personal access token, and tests. The mockups show
layout; screens are built with Nuxt UI components.
Custom actions use the `:verb` suffix, as the Runtime API does with
`POST /v1/turns:next`. The authoritative contract, error codes and
compatibility rules are in [chapter 4](04-planes-and-contracts.md); paths here
name the operations a screen depends on. Every mutating call carries an
operation key; a transport retry of the same intent reuses it. This key grants no execution rights.

## 2.4 The first result

"First result" is the moment a newly signed-in member reads a useful answer
from the personal agent. It is the primary v1 promise: **sign in → it works**
([ADR-0019](../adr/0019-review-items-and-v1-guards.md)). Because there is no
default model (owner decision 7), the explicit model choice is part of the
path, not a failure of it.

| Step | Actor | What happens | System work | Failure handled in |
|---|---|---|---|---|
| 1 | Member | opens the Kumoren URL, presses "Sign in with SSO" | OIDC authorization code flow with PKCE against the company IdP (Keycloak if bundled) | 2.5 states |
| 2 | Hub | maps IdP groups to teams | upsert of person by `(iss, sub)`, team bindings, role assignments; unmapped groups ignored | "no group" denial |
| 3 | Hub | creates the personal agent if absent | agent record, private bank `u:<person>`, defer team profile until context selection; no pod yet | idempotent by person; retried by operation key |
| 4 | Member | optionally links Mattermost | OAuth with Mattermost; link stored; no password | skip possible; link later from Home |
| 5 | Member | opens Chat; is asked to pick a model | list of models allowed by the selected team policy (§2.6), with capability marks (tool calling, streaming) from the endpoint probe | `04-model-select`: incompatible model cannot be picked for tool use |
| 6 | Member | sends the first message | conversation and turn created; agent pod woken from an empty snapshot; turn token minted; recall from memory | 2.7 states |
| 7 | Agent | streams the answer | model request through the model gateway with quota reservation; tool calls through the MCP gateway | 2.10 catalogue |
| 8 | Member | reads the answer, sees cost and model route | usage settled; turn ends with `final`; `home` archive saved | — |

Targets for this path (sign-in to first token, cold wake) are set and measured
in [chapter 14](14-performance-and-quality.md). The pilot acceptance in
[chapter 15](15-pilot-and-rollout.md) requires that every pilot member reaches
step 8 on day one without help from the platform team, except where the
"no group" denial is the correct outcome.

## 2.5 Screen: sign-in

![Sign-in, team binding and Mattermost link](mockups/01-login.png)

**Role.** Anyone who reaches the Kumoren URL. After sign-in the screen shows
the member's team binding and the optional Mattermost link; platform admins
see the same screen.

**What the screen shows.** The company name and the IdP that will be used
(issuer and client id, so a member can recognise a phishing copy); a single
"Sign in with SSO" button; a note that Kumoren stores no password; a note that
the first login creates the personal agent and a private memory bank with
default skills and tools; session length (30 minutes idle, 10 hours absolute, both
settings, [chapter 5](05-identity-and-security.md#551-web-and-messenger-sessions)); after sign-in, a table "IdP group → Kumoren team → role → status"
where unmapped groups are shown as ignored; the person's subject identifier
and mapping time; the Mattermost link panel with the linked handle; the state
of the personal agent (normally Sleeping after creation); version, licence and
"telemetry off" in the footer.

**Actions.**

| Action | Who | Result |
|---|---|---|
| Sign in with SSO | anyone | redirect to the IdP and back; session cookie |
| Link Mattermost account | member | OAuth with Mattermost; DMs for approvals and replies |
| Unlink Mattermost | member | link removed; pending approvals stay answerable in the web UI |
| Ask the administrator | member in "no group" state | shows the configured support contact |

**API calls.**

| Method | Path | Purpose |
|---|---|---|
| GET | `/auth/login` | start the OIDC flow (state, nonce, PKCE) |
| GET | `/auth/callback` | code exchange, ID token validation, group mapping, personal agent creation |
| POST | `/auth/logout` | end the web session (not the IdP session) |
| GET | `/api/v1/me` | person, teams, roles, session expiry |
| GET | `/api/v1/me/teams` | the group → team binding table |
| POST | `/api/v1/me/links/mattermost:start` | start the Mattermost OAuth link |
| GET | `/auth/mattermost/callback` | finish the link |
| DELETE | `/api/v1/me/links/mattermost` | unlink |
| GET | `/api/v1/agents/{agent_id}` | state of the personal agent |

**States.**

| State | Trigger | What the member sees | What the system does |
|---|---|---|---|
| Loading | callback received | "Checking your groups and team mapping…" | validates the ID token, reads groups, maps teams |
| Empty | first sign-in, no Mattermost link yet | link panel with "Link Mattermost account" | nothing is created in Mattermost until the member links |
| Denied | no IdP group maps to a Kumoren team | "No Kumoren group found for your account — ask your administrator to add you to a group, then sign in again." | no person record beyond an audit entry; no agent created |
| Error | IdP discovery or token endpoint unreachable (timeout 10 s) | "Sign-in is unavailable; retry or contact the platform team." | no partial state; check both outage and configuration |
| Recovery | session expired after its lifetime | "Session expired. Re-authorize with SSO; your drafts and the pending approval are kept." | drafts and checkpoints are server-side; re-authorization resumes the same screen |

Rules: the hub never accepts a password; the IdP is the only credential. The
group mapping is recomputed at every sign-in and checked again by the
background start check ([chapter 5](05-identity-and-security.md)). Group loss removes
the affected roles on detection (§5.5.2); no claim or protected response may rely on an old role.

## 2.6 Screen: home

![Personal home](mockups/02-home.png)

**Role.** Every member. Team admins and platform admins see the same personal
home for their own agent; team-wide views live under Team.

**What the screen shows.** The personal agent card with its state (Sleeping,
Waking, Awake, Error), runtime version (Kumoren Engine image and protocol), last
snapshot time, generation and size, memory bank with number of facts and open
team proposals, last wake time and cold-start duration. A warning banner when
files in `/work` are not saved, with the generation the next save will create.
Today's usage: turns, tokens, cost, jobs (running), approvals waiting with the
nearest deadline. A list of approvals waiting. Recent activity (turns, jobs,
approvals, tool calls, memory proposals) with cost per row. Audit retention
setting and a note that exports are masked. A "Your data" panel with export
and delete and an honest description of what each does.

**Actions.**

| Action | Who | Result |
|---|---|---|
| Open chat | member | goes to Chat with the personal agent |
| Wake now | member | starts the agent pod and restores the latest snapshot; usually not needed because wake is automatic on the next message |
| Save snapshot | member | saves the `work` archive explicitly; the warning disappears when the new manifest is published |
| Review approval | member | opens the approval card (`05-approval`) |
| Open Agent Planner, Schedules or Workspace | authorized reader | opens 22, 23 or 24 respectively; navigation alone never dispatches work |
| Export everything | member | one filtered archive per [§8.11](08-memory-and-knowledge.md), including eligible own `ta:` contexts and proposals |
| Delete my data | member | after a typed confirmation, erases personal state including all own `ta:` contexts and derivatives (§8.10), even where export is forbidden |

**API calls.**

| Method | Path | Purpose |
|---|---|---|
| GET | `/api/v1/agents/{agent_id}` | agent state, runtime versions, snapshot manifest summary |
| POST | `/api/v1/agents/{agent_id}:wake` | explicit wake |
| POST | `/api/v1/agents/{agent_id}/workspace:save` | explicit save of `work` (and `home` if dirty); returns the new generation |
| GET | `/api/v1/me/usage?period=today` | turns, tokens, cost, jobs |
| GET | `/api/v1/approvals?state=pending&mine=true` | approvals waiting |
| GET | `/api/v1/me/activity?limit=20` | recent activity |
| POST | `/api/v1/me/export` | start an export; returns export id |
| GET | `/api/v1/exports/{export_id}` | export status and authenticated hub handle (8.4; recheck sources at download) |
| DELETE | `/api/v1/me/data` | erase own data (requires a confirmation token from the dialog) |

**States.**

| State | Trigger | What the member sees | What the system does |
|---|---|---|---|
| Loading | agent waking | "Restoring snapshot generation N… runtime reported X MB read." | pod start, restore of `home` and `work`, digest check |
| Empty | no turns yet | "No turns yet — open Chat and ask your agent something." | nothing |
| Denied | member opens team quotas | "Team quotas are managed by the team leads; you can see personal usage only." | no data returned for the team |
| Error | agent pod failed to start (for example image pull denied by namespace policy) | "Agent pod failed to start. Retry or open Runtime rollout." (the link only for admins) | wake attempt recorded; snapshot untouched |
| Recovery | wake failed twice | "Snapshot kept. Ask an admin to check the runtime." | team/platform admin may restore a compatible team pin via §6; no member or per-agent override |

For a personal start with multiple eligible teams require explicit team selection before
model choice. Bind the profile, model restrictions and billing team to that context;
apply platform limits too. Never union permissions. Test disjoint teams: no implicit
choice, no T2 model in T1 and no payer switch on retry. A change requires a new root.

Rules: the unsaved-files warning is driven by the snapshot manifest, not by a
guess. The `home` archive is saved at every turn end; the `work` archive only
on sleep and explicit save ([chapter 6](06-hermes-lifecycle.md)). Before a job
submit or any action whose durability the member relies on, the UI asks to
save first (review B08).
On a mixed snapshot, show permitted sessions only. The hub verifies and filters
before pod delivery, signs the view against the source manifest and generation,
records exclusions and rechecks source access. Unknown is not permission. Notify
the member of omissions without revealing protected titles, contents or identifiers.

The delete dialog states the limits plainly: audit entries stay for the
configured retention without message content; erasure from backups completes
when the backup retention (`backup.retention`) expires; text that a person has
already read cannot be unread. Apply §8.10 automatically: anonymise published
proposals, delete unpublished ones and purge source-dependent personal data.
Never list inaccessible team facts or promise retention of erased sources.

## 2.7 Screen: chat

![Chat with the personal agent](mockups/03-chat.png)

**Role.** Members, with their personal agent or with a team or service agent
they may call. The same screen serves both; the header shows which agent and
which team context is active.

**What the screen shows.** The conversation with messages of the member and
the agent; tool call blocks (terminal commands, MCP calls) with state,
duration, arguments and output summaries; authorized attachments (personal `/work` or
immutable references for multi-caller agents, §6.2); the streaming answer with a cursor; a Stop button; the
message box with the selected model, the route through the gateway, tokens in
and out, cost of the turn and the reserved budget; a side panel "Turn N
details" with agent state, delegation chain id, a shortened turn token id,
deadline and time left, pending approval, and the retry policy. Banners for
reconnect and for model busy (429).
The model selects its strategy and working context. Tool previews link to separately
stored full results through current hub ACL checks; editing context cannot erase audit,
approvals, budget use or checkpoints.

**Actions.**

| Action | Who | Result |
|---|---|---|
| Send | member | new message; a turn starts or is queued in the agent's mailbox |
| Stop | member | the current turn is cancelled; tool calls in flight are cancelled where possible and reported |
| Attach file | member | personal upload or context-bound read-only reference; shown as an attachment |
| Change model | member | opens `04-model-select`; takes effect from the next turn |
| Open approval | member | opens the approval card for the pending `pending_approval` checkpoint |
| Open job | member | opens `11-job` for a `pending_job` checkpoint |
| Open chain | member | opens `08-delegation` for a turn that called another agent |

**API calls.**

| Method | Path | Purpose |
|---|---|---|
| GET | `/api/v1/conversations/{conversation_id}` | messages and turn summaries |
| POST | `/api/v1/conversations/{conversation_id}/messages` | send a message (operation key) |
| GET | `/api/v1/conversations/{conversation_id}/events?after={seq}` | conversation events by cursor (live via §17.5 SSE): tokens, tool blocks, state, cost; resumable by sequence number |
| POST | `/api/v1/turns/{turn_id}:cancel` | Stop |
| GET | `/api/v1/turns/{turn_id}` | turn details, checkpoint, chain, cost, actual model route |
| POST | `/api/v1/agents/{agent_id}/files` | attach under §6.2; never write to a shared directory |
| PUT | `/api/v1/conversations/{conversation_id}/model` | set the explicit model for following turns |
| POST | `/api/v1/approvals/{approval_id}:answer` | answer from the side panel (same as `05-approval`) |
| POST | `/v1/turns:next` | runtime side, not called by the UI: the agent pod takes the next turn |

**States.**

| State | Trigger | What the member sees | What the system does |
|---|---|---|---|
| Loading | turn started, no token yet | "Waiting for the first token from {endpoint}… N s elapsed." | reservation made, request in flight |
| Empty | new conversation | "No messages in this conversation — start with a task or attach a file." | nothing |
| Denied | a tool needs a grant the member's agent does not have | "Tool {name} needs a grant; request access from the team steward or admin." | the call is refused by the MCP gateway; the refusal is audited; the turn continues without the tool |
| Error | runtime unreachable (agent pod restarted) | "Runtime unreachable — agent pod restarted. The pending approval is kept; retry after wake." | checkpoint kept; turn ends with `error`; next message wakes the pod |
| Recovery | a retry after 429 succeeds | "Retry succeeded after N s: response resumed from checkpoint, no independent duplicate actions." | same operation key; tool calls already done are not repeated |
| Model busy | the endpoint returns a proven unbilled 429 within the wait | "Model busy (429). Retrying in N s — not switching models." | retry on the same route with backoff; no silent fallback (owner decision 7) |
| Reconnecting | SSE disconnected | "Reconnecting… your pending approval is kept. Attempt k of 5." | on reconnect the UI asks for events after the last sequence number; an approval already answered is not sent again |

Rules: the selected model and the actual route are always visible; when a
model is unavailable the turn fails with a clear message and the member picks
another model explicitly. Show final charges only on settlement; `final` may
still show pending maximum charges per §10.7. A turn that waits durably for a human,
a job or a delegated call ends with a checkpoint; the screen shows what it
waits for and the deadline, and the agent pod may sleep in the meantime.

## 2.8 Journeys

Each journey names its actor, its trigger, the screens it touches and the
outcome that proves it works. The acceptance tests in 2.12 refer to them by
number.

### J1. First sign-in and first answer

Actor: new member. Trigger: invitation to the pilot. Screens: `01-login`,
`04-model-select`, `03-chat`, `02-home`. Steps as in 2.4. Outcome: a streamed
answer from the personal agent with model and cost shown; the agent appears as
Sleeping on Home after idle time; a second message the next day is answered
with recall of the first conversation.

### J2. Daily work with an approval

Actor: member. Trigger: the member asks the agent to change something outside
the workspace (for example write to a database table). Screens: `03-chat`,
`05-approval`, Mattermost DM. The agent reaches a tool whose profile requires
approval; the turn ends with `pending_approval`; the approval card shows
initiator, target, arguments, changes, deadline and scope. The member answers
in the web UI or in Mattermost. Simple approve means `once`; `session` is
offered only with an explicit bound; `always` is not offered on the card and
is managed as a separate grant. The first valid answer wins; the other channel
shows “already answered” only while authorized. On deadline the request expires.
The gateway rechecks rights and binding before dispatch; the Engine only resumes
with a checked outcome and fresh turn token, never to execute the approved call.
After authorization consumes `once`, even failover before dispatch requires a fresh
card before another attempt. A lost response triggers reconciliation, not a resend.
Only eligible keyed (same key) or natural operations may retry an unknown outcome,
within bounds and with fresh approval or reauthorization of a live session or managed
grant. Unsafe unknowns require human resolution. Changed arguments require a new
operation; revocation stops new claims, not necessarily a previously accepted effect.
Show attempts separately from effects. Recheck read rights independently for each
probe and each display, including old links and stream replay (§5.7).

### J3. Heavy work in a job

Actor: member. Trigger: the agent needs more CPU, GPU or time than the
`terminal` container allows. Screens: `03-chat`, `11-job`, `02-home`. Before
submit the UI asks to save inputs (§2.6). Submit with an operation key; show queue,
resources, logs and Cancel. Per [§10.14](10-models-and-compute.md), `pending_job`
gets one authorized continuation on normal completion, none after suppression. An
inline terminal selection without checkpoint recovers the same result on the original
step, never a continuation. Lose the terminal poll and replay finish in both paths:
one result, respectively one and zero continuations. Recheck access before display.

### J4. Calling a team agent from a Mattermost thread

Actor: member of a team. Trigger: a question in the team channel addressed to
the team agent. Screens: Mattermost thread, `08-delegation`, `07-team`. The
adapter maps the thread to a conversation and the author to a person; the
team agent answers in the thread. If the team agent calls a service agent,
the call is synchronous through the hub, at most two edges from the root, with
rights narrowed at each hop to the intersection of the member, the parent and
the target; the original caller pays. Outcome: the answer is visible only to
the audience allowed by the intersection; the chain view shows each hop, its
rights, the payer and any denial reason ([chapter 7](07-team-agents-and-tasks.md)).

### J5. Sharing knowledge with the team

Actor: member and steward. Trigger: the member wants a fact or a
convention to become team knowledge. Screens: `13-memory`, `14-steward`. The
member proposes a fact from the personal bank; the proposal carries
provenance, taint and similar items. The §8.6.1 reviewer sees a diff against the
current version, the ACL of sources, and approves, edits, rejects or lets it
expire. Only after approval does the hub write the specific version into
`t:`. Outcome: another member's agent recalls the fact after approval and not
before; a rejected proposal is never recalled ([chapter 8](08-memory-and-knowledge.md)).

### J6. Scheduled work and revocation

Actor: member, then the IdP. Trigger: the member schedules a daily report.
Screens: `23-schedules` → `12-schedules`. Select a direct `job` target, scope and
expiry of the offline grant. For `card`, the same scheduler creates only a private
Planner card (22); opening Workspace (24) does not launch it. Before each effect,
retry or continuation recheck IdP and scopes. Defer on timeout, skip at the §5.6
limit. On group loss revoke affected grants and suspend affected schedules; on
disable cancel the person's runs and revoke all their grants. Show the reason and
time. Replay a tick after a lost ACK: use the §5.8 binding, never create a second
job, card or debit. Report without disclosing protected results ([chapter 5](05-identity-and-security.md)).

### J7. Export and deletion

Actor: member. Trigger: the member leaves the company or wants a copy.
Screens: `02-home`. Export produces one archive. Deletion removes personal
state as listed in 2.6 and records an audit entry without content. Outcome: a
search for the person's facts and files returns nothing; backups age out on
the configured retention; publication is handled as in §2.6 without a steward veto.

### J8. Leaving a team

Actor: IdP (group removal). Trigger: the member is removed from a team group.
Screens: none for the member; `19-audit` for the auditor. The next turn token
no longer carries the team's banks and tools; team agent conversations of the
member become read-only for the member's own past messages; derived data that
mixed team sources is filtered by the intersection of source ACLs at every
reuse. Outcome: the member's agent cannot recall team facts after the change;
what the member already read cannot be revoked, and the UI does not pretend
otherwise.

### J9. Team administration

Actor: team admin. Trigger: a new tool or budget is needed. Screens:
`07-team`, `16-skills`, `17-mcp`, `18-quotas`, `21-runtime-rollout`. The admin
grants a tool profile to the team agent, sets the combined compute and model budget (§10.7) within the
platform limit, publishes a team skill with an eval gate, and pins the runtime
image for a canary. Outcome: changes take effect at the next wake; every change
has an audit entry; rollback moves the label or the pin back.

### J10. Operator install, upgrade and restore drill

Actor: platform admin. Trigger: first install or a new release. Screens:
`20-admin-install`, `21-runtime-rollout`. Preflight checks external
dependencies before install (IdP, DNS, model endpoints, CA, S3, database,
quotas); postflight checks in-cluster objects after install (bundled services,
probe PVC with the given StorageClass, probe pod with the given RuntimeClass).
Upgrade repeats both. The restore drill restores into an isolated
environment, replays deletions and revocations, and sends nothing outbound.
Outcome: install and upgrade report the same checks in CLI and Helm; the drill
records measured RPO and RTO ([chapter 12](12-installation.md),
[chapter 13](13-operations-and-recovery.md)).

### J11. Incident investigation

Actor: auditor, optionally a break-glass operator. Trigger: a report of an
unexpected action. Screens: `19-audit`, `08-delegation`. The auditor searches
by chain id, person, agent or decision and sees masked arguments, the actual
model route, approvals and denials. If content is needed, the security auditor
requests a time-boxed break-glass grant approved by the break-glass approver (never the requester); every read
under it is audited and the owner is notified. Outcome: the chain of the
action is reconstructed without reading content unless break-glass was granted.

## 2.9 Role, screen, permission matrix

One matrix for roles, screens, `Authorizer` actions, main API operations and
the negative test that proves the boundary. "M" member, "TA" team admin, "S"
steward, "SO" service agent owner, "PA" platform admin, "AU" auditor.

| Screen | Roles | `Authorizer` action | Main operation | Negative test |
|---|---|---|---|---|
| `01-login` | anyone | `session.create` | `GET /auth/callback` | person without a mapped group gets no agent and no team |
| `02-home` | M | `agent.read`, `data.export`, `memory.export` for bank entries, `data.erase` | `DELETE /api/v1/me/data` | member A cannot export or erase member B's data |
| `03-chat` | M | `turn.create`, `turn.cancel` | `POST /api/v1/conversations/{id}/messages` | member cannot post into another member's personal conversation |
| `04-model-select` | M; PA registers endpoints | `model.select` | `PUT /api/v1/conversations/{id}/model` | a model outside the team policy cannot be selected; no default is applied when none is selected |
| `05-approval` | M, SO, TA when listed | `approval.read`, `approval.answer` | `POST /api/v1/approvals/{id}:answer` | an answer from a person outside the allowed audience, for an old request version, or after the deadline is rejected; the second channel shows "already answered" |
| `06-agents` | M, TA, PA | `agent.list` | `GET /api/v1/agents` | platform admin sees states and versions but not conversation content |
| `07-team` | TA (write), M (read) | `team.manage` | `PUT /api/v1/teams/{team_id}/budget` | team admin cannot raise the budget above the platform limit |
| `08-delegation` | M (own chains), AU | `chain.read` | `GET /api/v1/delegation/chains/{chain_id}` | a third hop, a cycle and a personal agent as target are denied and shown with the reason |
| `09-board`, `10-task` | M, TA | `task.review` | `POST /api/v1/tasks/{task_id}/reviews/{review_id}:accept` | an agent cannot accept its own result; only the current named human reviewer can |
| `11-job` | M | `job.submit`, `job.cancel` | `POST /api/v1/jobs/{id}:cancel` | member cannot cancel or read logs of another member's job |
| `12-schedules` | M, SO, TA | `grant.offline.issue`, `agent.schedule`, `schedule.write` | `POST /api/v1/agents/{agent_id}/schedules` | a revoked person's schedule is cancelled and its grants revoked |
| `13-memory` | M | `memory.read`, `memory.forget`, `memory.propose` | `POST /api/v1/memory/proposals` | member cannot read another member's `u:` bank or another caller's `ta:` state |
| `14-steward` | S or scoped substitute | `memory.approve` | `POST /api/v1/memory/proposals/{id}:approve` | an unassigned member cannot publish into `t:`; a rejected proposal is not recalled |
| `15-knowledge` | M (read), domain steward (publish) | `knowledge.read`, `knowledge.publish` | `POST /api/v1/knowledge/pages/{id}:publish` | a snippet whose source the reader cannot see is not shown |
| `16-skills` | M (read), TA (publish for team) | `skill.publish` | `POST /api/v1/skills/{id}/versions/{v}:label` | publish without a required passed eval gate is refused |
| `17-mcp` | M | `credential.connect`, `credential.revoke` | `POST /api/v1/connections/{connection_id}:revoke` | a new call under revoked credentials fails; prior claims remain subject to §4.14 |
| `18-quotas` | TA, PA; M (personal) | `quota.read`, `quota.manage` | `GET /api/v1/teams/{id}/usage` | member sees personal usage only |
| `19-audit` | AU, PA | `audit.read`, `audit.export` | `GET /api/v1/audit/events?chain_id=` | auditor sees masked fields; unmasking requires break-glass |
| `20-admin-install` | PA | `platform.manage` | `POST /api/v1/admin/checks:run` | a team admin cannot open the screen |
| `21-runtime-rollout` | PA; TA (team pin) | `runtime.rollout`, `runtime.pin` | `PUT /api/v1/teams/{team_id}/runtime-pin` | a pin to an image that failed the eval gate is refused |
| `22-planner` | M, private scope | `planner.read`, `planner.start` | `/planner` (UI), card detail and claim (§19) | read cannot launch; team membership does not reveal private cards |
| `23-schedules` | M, SO, TA within scope | `schedule.read` | `GET /api/v1/agents/{agent_id}/schedules` | unreadable schedules contribute no counts; a schedule reader cannot infer a private card ID |
| `24-workspace` | M, project/session scope | `workspace.read`, `workspace.control`, `workspace.handoff`, `workspace.publish` | `/workspace` (UI), session and handoff (§19) | observers cannot correct, stop, approve or publish; a denied deep link reveals nothing |

The detailed contracts for screens 04–24 are owned by the chapters named in
2.3; if a chapter changes an operation, it updates this row through the
integrator.

## 2.10 Failure and recovery catalogue

Failures the member can see, what Kumoren does, and how the member recovers.
Every message names the cause, what was kept, and the next action. No message
says only "something went wrong".

| Situation | What the member sees | What the system does | Recovery |
|---|---|---|---|
| IdP down at sign-in | sign-in unavailable | no new session; existing access stops at §5.5.1 freshness or sooner under §5.6 | retry later; admins check `20-admin-install` |
| IdP down at a scheduled run | schedule shows "IdP unavailable, deferred" | background start check fails closed: defer, no action | automatic retry with backoff; recheck before start; skip at the deferral limit |
| Session expired mid-work | re-authorize banner | drafts, checkpoints, pending approvals kept server-side | sign in again; the screen resumes |
| SSE drop | "Reconnecting…" with attempts | events are kept with sequence numbers | resume from last sequence; approvals not re-sent |
| Agent pod fails to start | Home: error with cause | snapshot untouched; wake attempt audited | retry; after two failures escalate to the admin (§2.6) |
| Proven unbilled model endpoint 429 within the wait | "Model busy, retrying, not switching models" | backoff on the same route; reservation kept | wait, Stop, or pick another model explicitly |
| Model endpoint down | turn error naming the endpoint | release only proven unused funds; hold maximum on uncertain billing (§10.7) | pick another allowed model |
| Budget exhausted | "Budget exhausted for {person/team}" before the request | no send or new draw; earlier liabilities remain covered | ask the team admin; wait for the period reset |
| Tool not granted | denied tool block | refusal audited; turn continues | request the grant |
| Tool error | tool block with exit code and output summary | result passed to the agent as an error | agent decides; member can Stop |
| Approval timeout | approval card shows "expired — denied" | resume with denial only if resolved and authorized | reconcile any unknown effect first |
| Job failed | job screen with logs and exit code | report under J3, subject to live rights | fix and resubmit with a new operation key |
| Unsaved files at sleep | Home warning before sleep is impossible; sleep saves `work` | `work` saved on sleep; pointer published after both digests | none needed; if save fails, the old generation stays current and the warning stays |
| Snapshot restore fails digest check | Home: error, previous generation offered | the newer manifest is not used | restore the previous generation |
| Delegated agent busy | chain shows `target_busy` | bounded queue, then controlled denial | retry later or ask directly |
| Group removed | team items disappear | next turn token without team claims | ask the team admin |
| Mattermost unavailable | web UI works; notifications queued | events deduplicated by id when delivered | use the web UI |

## 2.11 Accessibility

The web UI must meet WCAG 2.2 level AA (WCAG 2.2 — adopt —
https://www.w3.org/TR/WCAG22/). Specific requirements:

1. **Keyboard.** Every action is reachable by keyboard in a logical order;
   focus is always visible; Send is `Enter`, new line `Shift+Enter`, Stop is
   reachable with one key from the message box; approval buttons are never
   focused by default, so a stray `Enter` cannot approve.
2. **Screen readers.** The streaming answer is in a polite live region that
   announces completed sentences, not every token; tool blocks have a
   heading with tool name and state; state changes (Sleeping → Waking →
   Awake, reconnect, model busy) are announced once.
3. **Approval cards.** Initiator, target, arguments, changes, deadline and
   scope are text, not only colour or icons; the remaining time is announced
   on focus, not continuously.
4. **Contrast and colour.** Text contrast at least 4.5:1; status is never
   shown by colour alone (state name in text next to every badge).
5. **Motion.** Streaming cursors and spinners respect "reduce motion";
   no content flashes more than three times per second.
6. **Zoom and reflow.** At 400 % zoom and 320 CSS pixels width all screens
   reflow to one column without horizontal scrolling, except data tables and
   diffs, which scroll inside their own container.
7. **Time and language.** Times are shown in the person's time zone with
   the zone on hover; deadlines also as remaining time. The UI text is
   English in v1; all strings are in one catalogue so translations can be
   added without code changes. Model answers keep the language of the
   question.
8. **Target size.** Interactive targets are at least 24 × 24 CSS pixels.
9. **Mattermost parity.** Every approval and notification in Mattermost has a
   text equivalent and a link to the web screen; buttons in Mattermost have
   text labels.
10. **Errors.** Error messages are associated with the field or block they
    refer to and say how to recover.

Verification: automated checks (axe-core rules or equivalent) on all 24
screens in CI, plus a manual keyboard and screen reader pass on sign-in, home,
chat and approval before the pilot ([chapter 16](16-acceptance-and-release.md)).

## 2.12 Acceptance

1. J1: a pilot member without prior setup signs in, picks an allowed model,
   and reads a streamed answer; no default model is applied at any point.
2. A person without a mapped IdP group sees the denial of 2.5 and no agent,
   bank or team binding is created.
3. A stream drop during a pending approval followed by reconnect shows the
   same pending approval; answering it once produces one decision for the
   action, not proof of its effect; answering again in Mattermost shows "already answered".
4. An ambiguous 429 stops without automatic resend and retains the maximum (§10). A proven unbilled 429 within the wait is shown as "model busy" and retried on the
   same route; the audit records the same model and endpoint for every
   attempt.
5. Home shows the unsaved-files warning whenever the latest `work` archive is
   older than the latest file change in `/work`, and clears it only after the
   new manifest is published.
6. Every negative test in the matrix of 2.9 is automated and passes.
7. Export only currently readable §8.11 entries. Revoke a source before download:
   no disclosure. Erase, then restore a prior backup: no personal or caller-private
   marker in search, recall or derivatives. Show §2.6 retention limits.
   Disconnect after provider acceptance, cross midnight and race a job: no reuse
   of the outstanding maximum (§10.7).
8. J6: disabling a person in the IdP cancels the next scheduled run and
   revokes all offline grants of the person; an IdP timeout defers the run.
9. Every failure in 2.10 has a message that names the cause, what was kept
   and the next action (string catalogue review).
10. The accessibility checks of 2.11 pass on all screens.
11. From Home follow Schedules → Daily comparison → Compare runs → Atlas. Repeat
    as an observer and after revocation, including Back and SSE reconnect. No unauthorized
    controls, cached previews, counts or launch (WS-01–03, WS-08).

## 2.13 Decision records

Used: [ADR-0005](../adr/0005-access-layer-and-policy-engine.md),
[ADR-0017](../adr/0017-task-workspace.md),
[ADR-0018](../adr/0018-hub-and-ui-elixir-liveview.md) (backend; UI part superseded),
[ADR-0019](../adr/0019-review-items-and-v1-guards.md),
[ADR-0020](../adr/0020-memory-layer.md),
[ADR-0036](../adr/0036-web-ui-vue-nuxt-pinia.md),
[ADR-0035](../adr/0035-provenance-modes.md). Created: none.
