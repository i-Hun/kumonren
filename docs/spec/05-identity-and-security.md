# 5. Identity and security

Purpose: this chapter defines who acts in Kumoren, what each actor is allowed to do, and how that
permission is withdrawn. It specifies the threat model, roles and grants, how IdP group changes
take effect, the `IdpStatus` adapter and the background start check (closes review B01), revocation,
the approval card shared by web and Mattermost (closes review B14), and secret handling in the
vault. Wire formats live in [04-planes-and-contracts.md](04-planes-and-contracts.md); this chapter
defines the rules those contracts enforce.

## 5.1 Building blocks and provenance

| Block | Provenance |
|---|---|
| OIDC login (authorization code + PKCE) to the company IdP | OpenID Connect Core 1.0 — adopt — https://openid.net/specs/openid-connect-core-1_0.html |
| Bundled IdP (optional) | Keycloak — adopt — https://github.com/keycloak/keycloak |
| BEAM OIDC client behind a typed Gleam boundary in the hub | oidcc — adopt — https://github.com/erlef/oidcc |
| JWT signing of turn tokens, mutation grants, delegation tokens | JOSE (Erlang library) — adopt — https://github.com/potatosalad/erlang-jose |
| `Authorizer` interface with own RBAC and delegation tables | own, no reference |
| `IdpStatus` adapter interface and the background start check | own, no reference |
| IdP status via token introspection / admin API | OAuth 2.0 Token Introspection (RFC 7662) — idea — https://www.rfc-editor.org/rfc/rfc7662 |
| Future provisioning (after v1) | SCIM 2.0 (RFC 7644) — idea — https://www.rfc-editor.org/rfc/rfc7644 |
| Approval scopes `once` / `session` / `always` | Claude Code permission modes — idea — https://docs.anthropic.com/en/docs/claude-code/iam |
| Approval card in Mattermost | Mattermost interactive messages — adopt — https://developers.mattermost.com/integrate/plugins/interactive-messages/ |
| Vault (envelope encryption of tool credentials in PostgreSQL) | OTP crypto — adopt; [Cloak](https://github.com/danielberkompas/cloak) — design reference only; OTP docs — https://www.erlang.org/doc/apps/crypto/crypto.html |
| Key encryption key | company KMS through a pluggable key provider — own, no reference |
| MCP credential injection per call | agentgateway — adopt+extend — https://github.com/agentgateway/agentgateway |
| Provider transport | LiteLLM (MIT core) — adopt — https://github.com/BerriAI/litellm |
| Provider keys kept out of pods | Gleam policy proxy — own — [chapter 10](10-models-and-compute.md) |

The reasons for rejecting other access stacks (OPA, OpenFGA, SpiceDB) are recorded in
[../architecture.md#75-policy-engine-opa-vs-cedar-vs-own](../architecture.md#75-policy-engine-opa-vs-cedar-vs-own)
and [../references.md](../references.md). This chapter does not repeat them.

## 5.2 Threat model

Assets, in order of damage on loss: tool credentials (refresh tokens, team service credentials),
the ability to perform mutations in upstream systems, personal and team memory, conversation
content, the audit trail, model and compute budget.

Trust zones Z0–Z7 are defined in
[04-planes-and-contracts.md#42-planes-and-trust-zones](04-planes-and-contracts.md#42-planes-and-trust-zones).
The table below is binding. Each row names the control that must exist in v1 and the test in
5.14 that proves it.

| # | Threat | Actor / entry point | Control in v1 | Residual risk |
|---|---|---|---|---|
| T1 | A disabled employee's agent keeps working in the background (schedules, retries, job continuations) | IdP disables the account; the hub still holds offline grants | Short web sessions (5.5); `IdpStatus` check before every background start, retry and continuation (5.6); revocation cancels runs and revokes offline grants (5.7) | Work started before the disable may finish its current step (local turn bounded by token lifetime; accepted external effects may arrive later, §5.7) |
| T2 | Prompt injection in tool output or documents makes the agent perform a mutation | Z6 content read by Z3 | Content is data (04 rule 5); taint; mutations need `mutations:authorize` with policy and, where configured, a human approval bound to the parameters hash (5.9) | An approver may approve a harmful request they did not read; the card shows arguments and diff to reduce that risk |
| T3 | Approval replay or substitution: approved call A, executed call B | compromised `agent` container or gateway bug | Approval bound to `operation_key`, `params_hash`, `request_version`, deadline; gateway receives a single-use mutation grant (§5.4.4) bound to the same hash ([04-planes-and-contracts.md#412-epoch-checked-mutations](04-planes-and-contracts.md#412-epoch-checked-mutations)) | none known within the model |
| T4 | Approval by the wrong person (forwarded Mattermost message, shared channel) | Z0 | Answer bound to the verified identity of the clicker and the allowed audience of the card (5.9.4) | A legitimate approver acting under coercion |
| T5 | Credential exfiltration from the agent pod | `agent` or `terminal` container, malicious skill | No tool credentials or provider keys enter Z3/Z4; scoped tokens only (§5.4.4); egress through proxy | A turn token stolen during its lifetime is bounded by expiry, current rights and online checks |
| T6 | Privilege widening through delegation | agent A calls team agent B with broader rights | Rights per hop = user ∩ narrowed parent ∩ target; service keys never widen; depth ≤ 2 ([07-team-agents-and-tasks.md](07-team-agents-and-tasks.md), ADR-0023) | none known within the model |
| T7 | Stale group membership grants access to another team's data | IdP group removed, user session still alive | Groups re-read at every session refresh (≤ 15 min) and at every background start; derived data re-checked at reuse ([08-memory-and-knowledge.md](08-memory-and-knowledge.md)) | What a human already read cannot be un-read |
| T8 | Service agent outlives its owner | owner leaves the company | Every service agent has exactly one human owner; owner revoked → service agent `suspended` until a new owner is assigned (5.6.5) | none |
| T9 | Split brain in the hub executes the same mutation twice | network partition, pooled connection loses a lock | Leadership on dedicated non-pooled connections, epoch checks, operation keys, reconciliation (ADR-0026) | Upstreams without idempotency need a human to reconcile |
| T10 | Insider with platform admin reads users' memory or conversations | Z0 admin | Admins have no read access to content by default; break-glass is time-boxed, reasoned, approved and visible to the subject (5.12) | A colluding admin and approver |
| T11 | Audit tampering | admin, compromised hub replica | Append-only audit table with hash chain; export to SIEM; DB role of the hub cannot `UPDATE`/`DELETE` audit rows | A full DB superuser can rewrite history; detected by the hash chain against the last SIEM watermark |
| T12 | Leaked vault data or backup | Z7 storage | Envelope encryption: data keys wrapped by the KMS key; backups contain ciphertext only; key access is a separate permission (5.11) | A party with both the backup and KMS access |
| T13 | IdP outage leads to unchecked background work | Z7 | Timeout → defer, never assume active (5.6.3) | Background work is late during the outage |
| T14 | Messenger account takeover approves actions | Z0 Mattermost | Mattermost user mapped to `(iss, sub)` only by a signed link flow from a web session; card audiences can require web-only answers for high-risk actions (5.9.5) | A Mattermost account takeover can still approve medium-risk cards in the window until the link is revoked |

Out of scope for v1 (documented, not mitigated): a compromised Kubernetes control plane, a
compromised IdP, side channels between pods on one node beyond the chosen RuntimeClass, and
malicious model endpoints that the operator registered on purpose.

## 5.3 Principals

Kumoren distinguishes the actors below. A principal is the party whose rights apply. An actor is
the party that performs an action. The audit stores both (`actor_type`, `on_behalf_of`,
[../architecture.md#81-logs](../architecture.md#81-logs)).

| Principal type | Identity key | Created by | Can be revoked by | Can start background work |
|---|---|---|---|---|
| Human | `(iss, sub)` from OIDC ([ADR-0005](../adr/0005-access-layer-and-policy-engine.md)) | first login | IdP (disable, delete, group removal), platform admin (hub-side block) | yes, through offline grants |
| Personal agent | `agt_…` owned by exactly one human | hub, at the human's first login | follows the human | only through the owner's offline grants |
| Team agent | `agt_…` owned by a team | team admin | team admin, platform admin | yes, through a team grant issued by a team admin; each run that acts for a user also checks that user |
| Service agent | `agt_…` with one **named human owner** and a team | team admin, owner must be a team member | owner revoked → suspended; team admin, platform admin | yes, through grants the owner holds; the owner is checked at every background start |
| Agent pod | `pod_…` credential per wake | hub executor | hub (sleep, kill) | no; it only executes turns |
| Gateway | service token + mTLS | install | operator (rotation) | no |
| Break-glass session | `bg_…` bound to an auditor | auditor request + approver | expiry, approver, auditor | no |

Rules:

1. An agent never holds rights of its own. Every action of an agent is evaluated for a principal:
   the human for a personal agent; for a team agent the calling human (interactive) or the team
   (scheduled team work). A service agent on its own schedule is capped by its owner’s rights;
   human calls stay within caller rights as well (§7).
2. A service agent's rights must be a subset of its owner's current rights at grant time and at
   every background start. If the owner loses a right, the service agent loses it too. This is
   the "service keys never widen" rule of delegation applied to ownership.
3. Login names and e-mail addresses are attributes. They never key a grant, an approval audience or
   a Mattermost link.
4. Local username and password accounts exist only in single-node trial mode and are rejected by
   the install check in cluster mode ([12-installation.md](12-installation.md)).

## 5.4 Roles and grants

### 5.4.1 Roles

Roles are assigned per scope (platform or one team). The hub derives team roles from IdP groups
through a mapping table (`team_group_mappings`: `team_id`, `group_claim_value`, `role`). It can
also hold hub-managed assignments for teams that have no IdP group. A hub-managed assignment is
marked as such in the UI and audited. Access requires at least one current assignment, from an IdP
group or hub-managed; removing the last assignment ends access with the same revocation path.

| Role | Scope | Can | Cannot |
|---|---|---|---|
| Platform admin | platform | IdP and `IdpStatus` config, model endpoints, MCP servers, platform skills, quotas, runtime versions, team creation | read memory, conversations, approvals content or tool credentials of anyone; approve on behalf of others |
| Security auditor | platform | read the audit stream with masking, export to SIEM, request break-glass | change any config; approve break-glass for themselves |
| Break-glass approver | platform | approve or deny a break-glass request of another auditor | open break-glass for themselves |
| Team admin | team | members not mapped from IdP, team agents, service agents and their owners, team skills, team tools and team credentials, team budget, team grants | other teams; content of members' personal agents |
| Steward | one per team, pending replacement on vacancy | team proposals as §8.6.1 reviewer; review managed grants (§5.10) | self-review or self-grant |
| Proposal reviewer | one proposal version | `memory.approve` with team, project and evidence rights; selection and substitution only under [§8.6.1](08-memory-and-knowledge.md#861-the-steward) | general queue access or authority after reassignment |
| Domain owner | platform-admin assignment per domain | assign one human domain steward by versioned audited change; manage authorized drafts | publish by ownership alone |
| Domain steward | assigned domain | review and publish with `knowledge.publish` and §8.12 human step-up | publish own draft or override source ACL |
| Member | team | own personal agent, own tool connections, use team agents, request approvals, answer approvals addressed to them | other members' agents or data |
| Service agent owner | one service agent | approve its grants, receive its approvals, re-issue its offline grants | widen its rights beyond their own |

Separation of duties: a person may hold several roles. A decision whose requester and approver
would be the same human is refused with `self_approval_forbidden`. This covers break-glass,
`always` grants and steward review of one's own proposal. The only exception is the `once` and
`session` approval of ordinary tools on behalf of the interactive root human (personal,
team or delegated): that human may approve only within §5's audience and policy. Log the
requesting agent, root and actual approver separately. Test both web and Mattermost across
these three paths and all modes, including denial of self-issued permanent authority.

### 5.4.2 Actions

For BOARD and Knowledge, UI, HTTP and MCP require the same resource action below plus
§7 board/role or §8 scope/source checks. MCP additionally requires permission to invoke
the tool. Test each mapping with minimum rights, then remove each prerequisite in turn.

Authorization is evaluated by the `Authorizer` (own, no reference) on
`(principal, actor, action, resource, context)`. Actions are namespaced strings. v1 actions:

| Namespace | Actions |
|---|---|
| `task.*` | `task.read` (list/get), `task.create` (including create_subtask), `task.assign`, `task.comment`, `task.set_status`, `task.attach_artifact`, `task.return_result`, `task.review` (human accept/return), `task.run` (start/stop), `task.edit` (fields and dependencies) |
| `session.*` | `session.create` |
| `data.*` | `data.export`, `data.erase` |
| `turn.*` | `turn.create`, `turn.cancel` |
| `model.*` | `model.select` |
| `chain.*` | `chain.read` |
| `skill.*` | `skill.publish` |
| `registry.*` | `registry.read`, `registry.upload`, `registry.publish`, `registry.pin`, `registry.attest` within §9 scope and role limits |
| `credential.*` | `credential.connect`, `credential.revoke` |
| `team.*` | `team.manage` |
| `quota.*` | `quota.read`, `quota.manage` |
| `platform.*` | `platform.manage` |
| `runtime.*` | `runtime.rollout`, `runtime.pin` |
| `knowledge.*` | `knowledge.read`, `knowledge.draft`, `knowledge.publish` (operation map §8) |
| `agent.*` | `agent.read`, `agent.list`, `agent.chat`, `agent.configure`, `agent.schedule`, `agent.delegate`, `agent.suspend` |
| `tool.*` | `tool.read`, `tool.write` per MCP server and tool, with resource patterns |
| `memory.*` | `memory.read`, `memory.retain`, `memory.propose`, `memory.approve`, `memory.forget`, `memory.export`, `memory.read_foreign` |
| `job.*` | `job.submit`, `job.cancel`, `job.read` |
| `compute.*` | `compute.priority.high` in addition to `job.submit` for high priority |
| `grant.*` | `grant.offline.issue`, `grant.managed.request`, `grant.managed.approve`, `grant.revoke` |
| `approval.*` | `approval.read`, `approval.answer` |
| `schedule.*`, `planner.*` | `schedule.read`, `schedule.write`, `planner.read`, `planner.create`, `planner.start` |
| `workspace.*` | `workspace.read`, `workspace.control`, `workspace.handoff`, `workspace.publish` |
| `admin.*` | `admin.config`, `admin.team`, `admin.model`, `admin.runtime` |
| `audit.*` | `audit.read`, `audit.export`, `audit.break_glass` |

Personal archives require `data.export`, bank contents additionally `memory.export`; erasure
requires `data.erase` (§8.11). No action implies another. Default deny. A `forbid` rule overrides any `permit`. Each decision emits an audit event with
`rule_id`. The resolved scopes for a turn are carried in the turn token. The gateways enforce
them locally as ceilings, not proof of current access (§5.7). Mutations additionally go online through `mutations:authorize`
([04-planes-and-contracts.md#48-gateway-api-and-turn-token](04-planes-and-contracts.md#48-gateway-api-and-turn-token)).

### 5.4.3 Grant types

A grant is a durable row in the hub that permits a principal to have an action performed without
a fresh human decision. All grants share the fields `grant_id`, `type`, `principal`, `agent_id`,
`actions`, `resources`, `issued_by`, `issued_at`, `expires_at`, `revoked_at`, `revoked_reason` and
`version`.

Durable permission is not a credential. Bind grants to issuer and beneficiary, agent, target,
resource selector, tool/schema, grant and policy versions and any applicable chain and root payer.
On every use verify both principals, current grant version and scope in the Hub; apply §5.6
without a live session. No grant survives issuer revocation. Personal offline grants belong to the owner, team grants to the issuing team admin and service
ones to the current owner. Offline writes also require explicit inclusion in the bound team's
`offline_write_allowed`, even for personal agents; otherwise read-only. Only an independent
steward or team admin may activate a managed request (§5.10).

### 5.4.4 Authority lifetimes

This table governs access windows, not execution timeouts. Clip each to every applicable upstream
deadline and grant. Reissue never widens scope, resets spend or revives a revoked lineage.

| Authority and holder | Maximum validity | Renewal | Earlier stop |
|---|---|---|---|
| Hub turn JWT for assigned runtime, including each delegated hop | 1–5 min configured, clipped to turn, parent and chain deadlines | live heartbeat only per [§4.5.2](04-planes-and-contracts.md#452-rules); suspend on expiry, pod credential only on that recovery path | turn ends, assignment or epoch lost, chain cancelled |
| Job token for one executor attempt (`job:<job_id>`, named audience, grants and §10.7 sublimit) | remaining job deadline, at most 24 h | issue at dispatch, no rolling extension | attempt fenced, stop, job end or grant loss |
| Signed MCP selector for the exact receiver and request (§9.3.3) | 60 s maximum, clipped to underlying authority | none | nonce consumed or authority lost |
| Gateway mutation grant / reconciliation probe | 30 s maximum, exact attempt or probe | none; §4.14 | one claim, expiry or stale fence |
| Agent session approval for named actor, approver, tool and resource | fixed displayed end ≤ 8 h from agent session start, clipped by approving web session absolute end if applicable | none, including repeated cards | either bound session ends, MM link lost for MM approval, rights lost |
| Human step-up (§8, §17 and every `step_up` permission) | verified OIDC `auth_time` age 0–300 s at issue and commit, same issuer, subject and live session | interactive login only | single use for the bound intent; missing, future or stale proof returns `reauth_required`, even after a successful popup |
| Offline grant | `grants.offline.maxDays` (default 7, ceiling 30) | new explicit grant | owner, group or role loss |
| Managed grant | `grants.managed.maxDays` (default and ceiling 90) | new independent review | role, schema or selector change invalidating scope |
| Authenticated wake view handle / personal export handle | 5 min / 10 min | none; new gate for new issue | wake registration / archive removal, source or version loss (§8.11) |
| External MCP user exchange | same window as turn JWT, capped by caller credential | fresh authenticated exchange only | logout, unlink or PAT revocation |

**Live gate for every row.** On issue, renewal, protected read or delivery (including ranges),
reservation, authorization and dispatch claim, require online Hub validation of current principal,
issuer, assignments, scopes, sources, epochs, remaining budget where applicable and revocations.
Apply §5.6 freshness; deny on unknown. JWKS, cache and long poll are not permits. Serialize with
revocation: no new admission after its commit, even on existing connections. Stop local work per
§5.7; earlier accepted effects require reconciliation. Never grant a job storage prefix: only
exact authenticated method/object handles under §10.11.1, bounded by the same attempt.

## 5.5 Sessions and group changes

### 5.5.1 Web and messenger sessions

| Session | Lifetime | Refresh | On refresh |
|---|---|---|---|
| Browser session (cookie, `HttpOnly`, `Secure`, `SameSite=Lax`) | idle 30 min, absolute `session.absoluteHours` (default 10) | silent OIDC refresh every `session.refreshMinutes` (default and ceiling 15) | re-read `sub` status and group claims; recompute team roles; push `session.changed` to open UI streams ([chapter 17](17-web-ui.md#176-sessions-and-authentication)) |
| UI event stream (Wisp/Mist SSE) | bound to the browser session | reconnect re-validates the session | state is restored from durable rows by cursor; approvals are not re-sent ([chapter 17](17-web-ui.md#1754-reconnect-without-re-sending-an-approval), [ADR-0018](../adr/0018-hub-and-ui-elixir-liveview.md) slice) |
| Personal access token (automation) | max 90 days, scoped | none | checked against `IdpStatus` under §5.5.1 and stricter §5.6 checks on each use |
| Mattermost link | until unlinked or the human is revoked | none | each interactive action re-resolves the linked `(iss, sub)` and runs the same checks as web |

A rejected current credential ends the affected session (§5.6.1). During an outage the browser
shell may survive to its session limits, not its permissions. Require successful identity and
group evidence less than 15 min old for ordinary interaction, including heartbeat and model use;
otherwise require fresh verification or suspend. Stricter §5.6 and §5.7 checks always win:
no stale fallback for protected results, writes or background work. Logout and Stop remain available.

### 5.5.2 Group changes

Group membership is the source of team roles. v1 has no SCIM (owner decision 6), so the hub learns
about group changes at these points:

1. at every interactive session refresh (≤ 15 min);
2. at every background start and other fresh status check (5.6), which returns groups;
3. at an explicit "sync now" by a team admin, which queries `IdpStatus` for every member;
4. during the inactive caller sweep (§8.5).

When the hub detects a change it applies it in one transaction and emits `principal.groups_changed`.

| Change | Effect |
|---|---|
| Added to a mapped group | role granted; only wakes in the selected team context resolve its defaults (§9.4); no grants are created automatically |
| Removed from a team | role removed; open turns that use team scopes get `forbidden` at the next heartbeat or mutation; session, offline and managed grants on that team's resources are revoked; schedules of the personal agent that use team resources are suspended with reason `group_removed`; derived data whose ACL included the team is re-checked at reuse ([08-memory-and-knowledge.md](08-memory-and-knowledge.md), ADR-0024) |
| Removed from the team that owns a service agent the person owns | service agent is `suspended` until a new owner is assigned (5.6.5) |
| Admin, reviewer, owner or steward role removed | pending decisions they hold are returned to the queue; invalidate dependent grants and unused approvals; accepted attempts follow §5.7 |
| Group renamed in IdP | no effect if the claim value is unchanged; otherwise treated as remove + add; the admin page shows mappings with zero members |

What a human already read before the change cannot be revoked. The UI states this on the team
member removal screen.

## 5.6 IdpStatus adapter and the background start check

This section closes review **B01** together with 5.7 and
[ADR-0022](../adr/0022-background-start-check-and-revocation.md).

### 5.6.1 The adapter interface

`IdpStatus` is a typed Gleam interface in the hub (own, no reference). Both functions are required:

| Function | Input | Output | Timeout |
|---|---|---|---|
| `status(principal)` | `iss`, `sub` | `Result(Status, StatusError)`; `Active(groups, checked_at)`, `Disabled(reason)` or `NotFound`; errors `Timeout`, `Unavailable`, `ReauthenticationRequired`, `Misconfigured` | `idp.status.timeoutMs` (default 3,000) |
| `health()` | — | `Result(Nil, StatusError)` | 5,000 ms |

v1 ships three implementations:

| Adapter | Mechanism | Fits |
|---|---|---|
| `oidc_refresh` | the hub holds a refresh token per human (encrypted in the vault, issued at login with `offline_access`) and performs a refresh grant; success and the fresh ID token groups mean active; rejection blocks access pending verification, not proof of disable | any OIDC IdP that revokes refresh tokens on disable (Keycloak, Entra ID, Okta) |
| `keycloak_admin` | Keycloak admin REST: user `enabled`, group membership | bundled or company Keycloak |
| `http_webhook` | `POST` to a company endpoint with `iss`, `sub`; response `{status, groups}`; mTLS | any IdP with a company-written bridge |

The `oidc_refresh` adapter must be verified at install: the postflight disables a test user and
checks that the refresh fails. IdPs that keep refresh tokens valid after a disable fail this check
and must use another adapter ([12-installation.md](12-installation.md)).

Serialize all refresh users, including login sessions, per `(iss, sub)` with a durable fenced
single-flight claim. Persist credential version and in-flight marker before I/O; CAS the rotated
secret and fresh result together, then release. Discard stale responses; waiting starts re-read
and run their own fresh check. Lost rotation response or leader loss leaves the credential
uncertain: block reuse, require independent status and secure reauthentication, never retry the
old secret. Current `invalid_grant` ends the affected credential and sessions, blocks dependent
authority and requires reauthentication. Only confirmed disable/deletion or explicit block
revokes the principal. A disable test must prove denial, not merely a network failure.

Results are cached for `idp.status.cacheSeconds` (default 60, max 300). Cache entries are
keyed by `(iss, sub)` and dropped on any revocation event. Cached status is advisory:
never reuse a positive result for a background start, approval decision, reconciliation probe or
protected delivery, tool authorization or effect claim. Obtain fresh identity and group evidence for these checks; fail closed if
unavailable. Fetch external evidence outside SQL transactions, then validate its binding and
unchanged authority versions under the same locks as admission. A disabled IdP account is not
observable by the Hub until a check or notification reaches it.

### 5.6.2 Where the check runs

The background start check is mandatory before each of the following. No code path may start such
work without calling `background_start.check`. A unit test enumerates the call sites, and a
CI module-boundary check forbids enqueuing the listed Oban workers directly.

| Trigger | Principal(s) checked |
|---|---|
| Scheduled run of a personal agent | owner human |
| Scheduled run of a team agent acting for the team | team admin who issued the team grant (must still be team admin) |
| Scheduled run of a service agent | service agent's owner |
| Scheduled card creation or automatic Planner start | as for the corresponding agent above; also check the card owner and grant issuer; each effect needs separate authority |
| Retry of any failed background run | same as the run |
| Continuation after `pending_job` or `pending_call` | principal of the turn |
| Continuation after `pending_approval` | the approver is checked at answer time (5.9); the principal of the turn is checked before the continuation |
| Delegated call | every human principal in the chain |
| Wake of a pod for a messenger message received while the hub had no live web session | the sender, resolved through the Mattermost link |

Interactive chat uses §5.5.1; it never exempts a protected operation from §5.6.1.

### 5.6.3 Decision table

| `IdpStatus` result | Hub decision | Run state | Grants | Notification |
|---|---|---|---|---|
| `active`, groups unchanged | start | `running` | unchanged | none |
| `active`, groups changed | apply 5.5.2 in the same transaction, then re-evaluate the run's scopes; start if still permitted, otherwise `skipped` with `scope_lost` | `running` or `skipped` | per 5.5.2 | owner, if skipped |
| `disabled` or `not_found` | do not start; execute revocation (5.7) | `cancelled` | all offline, session and managed grants of the principal revoked | team admin; the owner if they are a different human |
| `error: reauthentication_required` | current rejection or uncertain rotation (§5.6.1); no start, no automatic refresh retry | `skipped` | block dependent authority until fresh verification | prompt affected person securely |
| `error: timeout` or `unavailable` | do not start; defer with backoff 1, 2, 4 … min up to `background.idpDeferMax` (default 6 h), then `skipped` | `deferred` → `skipped` | unchanged | owner after the first deferral of a run older than 30 min; admin alert `KumorenIdpStatusUnavailable` |
| `error: misconfigured` | do not start; mark background disabled platform-wide until fixed | `deferred` | unchanged | admin alert, critical |

A deferred run never starts from a cached `active`. Deferral never
turns into "assume active".

### 5.6.4 Install-time check and "no adapter"

At install and at every upgrade the postflight calls `health()` and `status()` for a configured
dedicated, allowlisted synthetic principal; restore it in `finally`, never disable a real user. Outcomes:

- no adapter configured, or `health()` fails → the hub starts with `background.enabled=false`.
  Schedules, offline grants and background continuations cannot be created. The admin page shows
  the reason. Ordinary interactive chat remains available; checks requiring fresh evidence still fail closed.
- adapter healthy, but the disable test (5.6.1) fails → same as above, with the reason
  `adapter_does_not_detect_disable`.
- all pass → `background.enabled=true`.

The flag is re-evaluated by the leader every 5 minutes through `health()`. Three consecutive
failures switch background into deferral (5.6.3). They do not disable background, because the
adapter worked before. Health alone cannot clear a failed disable test.

### 5.6.5 Service and team agents: ownership

A service agent has `owner_principal` (a human `(iss, sub)`) and `owner_state`:

| State | Meaning | Can run | Transition |
|---|---|---|---|
| `owned` | owner active and a member of the agent's team | yes | owner disabled/removed → `orphaned` |
| `orphaned` | owner revoked or left the team | no; every background start returns `principal_revoked` with `reason=owner_revoked` | team admin assigns a new owner → `pending_owner_acceptance` |
| `pending_owner_acceptance` | new owner named | no | new owner accepts in the web UI → `owned`; grants of the old owner are not transferred, the new owner re-issues them |
| `retired` | deleted by team admin | no | terminal |

The agent's runtime state is `suspended` while not `owned`. Its schedules stay configured but do not
run. Its pod is put to sleep and its pending checkpoints are cancelled with `owner_revoked`.
Team agents are owned by the team, not by a person. `owner_principal` is null for them; a required
`accountable_admin_principal` contact receives notices and is checked for the admin role on team
grants. That contact has **no implicit grant** to data, tools, approvals, memory or budget, and is
not automatically in an approval audience. If the contact loses the role, another team admin must
be named by a current team or platform admin (audited CAS; no change to grants); the agent stays team-owned and does not become an orphaned service agent. Scheduled team
work runs only under a checked team grant; when its issuing admin loses the role, that grant is
revoked and another admin must re-issue it.

## 5.7 Revocation

Confirmed `disabled`/`not_found` or platform block triggers principal revocation. Group removal
including hub-managed removal (§5.5.2), credential failure (§5.6.1), grant or connection revocation
blocks the affected scope and its derivatives, not unrelated principals or resources.

### 5.7.1 Principal revocation sequence

Serialize every deny (including narrower grant, group and link removals) against admission.
Follow [§13](13-operations-and-recovery.md) for the independent, synchronous deny journal and
protected head before acknowledgement. A pending deny blocks use; on ambiguity, missing head,
gap or rollback keep the affected scope closed, including retries and restores. Do not wait for
WAL or a periodic export to make a deny durable. For a principal, apply these changes in one
epoch-guarded leader transaction (ADR-0026):

1. set `principals.state = revoked`, `revoked_at`, `revoked_reason`; bump `principals.version`;
2. revoke all offline, session and managed grants of the principal (`revoked_reason=principal_revoked`);
3. mark the principal's tool connections `revoked`. The refresh tokens are deleted from the vault
   after the transaction. Upstream revocation (RFC 7009) is attempted where the upstream supports it;
4. cancel all `scheduled`, `queued`, `checking`, `deferred` and `running` background runs of the principal and of service
   agents they own (owners → `orphaned`);
5. cancel open checkpoints (`pending_approval`, `pending_job`, `pending_call`) whose principal is
   revoked. Jobs receive a cancel through the executor with durable suppression (§10.14.1); preserve costs. Remove revoked approvers; cancel a
   pending card with no remaining eligible audience. Never substitute an admin;
6. end all web sessions and personal access tokens;
7. write `principal.revoked` to the audit stream and to the outbox for notifications.

The Hub rejects new authorizations and dispatch claims under revoked authority, including on
existing connections, and stops token renewal. Running turns stop at the next heartbeat or
mutation (at latest token expiry). The dispatch claim, not approval or grant issuance, is the
acceptance boundary [§4.14](04-planes-and-contracts.md#414-reconciliation-on-unknown-outcome).
A prior winner may already be in flight. Honor the original `send_deadline`; abort known stale
sends, never renew or reissue a claim. An accepted effect may land later. Strict exclusion
requires the receiver to check current authority, epochs and deadline at effect commit; disable strict operations
without that capability. Report outstanding claims at revocation, reconcile ambiguous outcomes
without replay and retain the maximum cost reservation while usage is unknown (§10).

**Two separate read decisions.** Before each permitted probe check the original actor's current
read rights, grant, connection and source ACL within the original ceiling and selector. A write
revocation need not revoke read. No fallback to service or admin credentials; no automatic probe
for `none`. Independently check the actual viewer, audience, context and source rights on every
projection, including old cards, answer conflicts, links, API, notifications and SSE replay.
If forbidden, omit even parameters, counts, links and results. Only an authorized incident
operator may receive a restricted notice without content rights: safe ID, time and “The action may
have occurred. Retry blocked.” An authenticated receipt may settle an outcome but never grants
access or resumes a revoked turn. When read authority is lost and proof is missing, retain `needs_human`; no continuation. Restored
rights alone trigger neither retry nor release. Apply §13 recovery holds even to new keys.

### 5.7.2 Time bounds

| Event | Detection or refusal of new admissions (not completion of accepted effects) |
|---|---|
| Account disabled in IdP, user active in browser | §5.5.1 freshness bound even on outage; actual detection requires IdP evidence |
| Account disabled, only background work | check before each start; after detection deny new admissions and stop local work within one turn token lifetime |
| Grant revoked in the UI | immediately for new claims, probes and reads that depend on it |
| Group removed | as for disable, scoped to the team's resources |
| Mattermost unlinked | immediately (link checked per interaction) |

### 5.7.3 Not revocable

The chapter states plainly what revocation cannot undo: messages already delivered to a human,
mutations already performed upstream, artifacts already downloaded, and memory a human already
read. Re-enabling an account does not restore revoked grants or connections. The human re-issues
them.

## 5.8 Offline grants and schedules

![Schedules and offline grants](mockups/12-schedules.png)

**Screen: schedules and offline grants.**
Role: member (own agent). A service agent's owner or a team admin sees the same screen for their
agent.
Actions: create a schedule (cron, agent, instruction, timezone, target), run now, disable, re-enable; issue an offline
grant (scope, expiry ≤ the configured maximum); revoke a grant.
API calls:
- `GET /api/v1/agents/{agent_id}/schedules` (authorized list with `target`, `next_run_at`, `last_result`, `state`);
- `POST /api/v1/agents/{agent_id}/schedules` (`cron`, `instruction`, `timezone`, required `target`; `Idempotency-Key`);
- `POST /api/v1/schedules/{schedule_id}:run`, `:disable` and `:enable` (same path prefix);
- `GET /api/v1/grants?type=offline&agent_id=…`;
- `POST /api/v1/grants` (`type=offline`, `actions`, `resources`, `expires_at`);
- `POST /api/v1/grants/{grant_id}:revoke`.

**One scheduler, two targets.** Screen [23](19-workspace.md) lists readable schedules across
agents; 12 shows one schedule and its occurrence history. Recheck permissions before showing
grants or following result IDs. Require exactly one tagged variant (`target.kind`):

- `job`: require a pinned `job_spec` template without `idempotency_key` (§10.14); submit one job, never a Planner card.
- `card`: require `card_template` with title, priority, dependencies, earliest start and launch
  mode (`manual` or `automatic`). Create one private card for this agent and owner. Never dispatch
  a job, wake an agent, open a session or charge execution for creation. Automatic eligibility is
  not consent: a later Planner claim requires separate launch rights, live offline authority for auto-start,
  capacity and budget (§19, WS-03).

Reject missing, unknown or mixed variants, mismatched owner or agent and changes under the same
request key. If a peer cannot preserve the target, disable scheduling on that path (including
N/N−1 rollout). Never infer a target from `instruction`. Validate the target and required scopes
(`job.submit` or `planner.create`) at creation and again after §5.6 checks at execution.

Persist the intended UTC instant and schedule revision, timezone, target snapshot, principal,
root payer (§10.7.1) and grant binding. Unique `(schedule_id, intended_at_utc)` identifies a cron occurrence,
not worker time or local clock text. Timezone changes affect only future unplanned ticks; preserve
pending keys. Skip nonexistent local times; for a repeated local time use the first instant only.
Run now uses a distinct manual occurrence keyed by schedule and `Idempotency-Key`, with the same
checks. In one fenced transaction lock the occurrence and current authority, check enabled state,
and commit its unique card or job intent, result reference, audit and any required queue insert
(§4.11.4). Roll back together. Retry after commit returns only the authorized projection of that
association; never recreate a deleted card or dispatch again. Disable fences new occurrences and stops pending launches; keep committed history, never confer launch rights through a card. Apply §13 holds on uncertain history.

States:
- **Loading:** the table skeleton is shown while schedules and grant expiry load.
- **Empty:** "No schedules", with a create action.
- **Error/denied:** 403 when offline grants for another team's tools are requested; those come only
  from that team’s authorized grant issuer. A run row shows "IdP unreachable, deferred" when
  `IdpStatus` timed out. A row shows "Cancelled, account disabled, grants revoked" after revocation.
- **Recovery:** when the IdP becomes reachable, recheck deferred work within the deferral limit. The row shows the actual
  start time and the delay. Recover missed ticks from the durable schedule cursor under §5.8; after the limit from intended time record `skipped` and notify, never reset on failover.
Re-enabling an account does not restore grants; the screen says so.

If `background.enabled=false` (5.6.4), the create buttons are disabled. A banner then names the
reason and links to the admin page.

Schedule run states: `scheduled → checking → running → succeeded | failed`. A run may also go
`checking → deferred → checking`, `checking → skipped`, `deferred → skipped`, or `scheduled | checking | deferred | running → cancelled`. Every
transition is an audit event with its cause and applicable `IdpStatus` result. For `card`, success means card creation, not execution.

## 5.9 Approvals

This section closes review **B14** together with
[ADR-0034](../adr/0034-approval-card-and-scopes.md). Approval is a decision by a human that one
specific tool operation may run. It is **not** acceptance of a task result. Acceptance of task
results is a separate act on the task card ([07-team-agents-and-tasks.md](07-team-agents-and-tasks.md)):
approving a write to a repository does not accept the task that produced it.

### 5.9.1 When an approval is required

`mutations:authorize` returns `approval_required` when policy says so. Default policy in v1:

| Action class | Default |
|---|---|
| `tool.read` | allow |
| `tool.write` on personal resources (own mailbox draft, own branch) | allow, unless the tool is marked `confirm` |
| `tool.write` on team or shared resources | `confirm` (approval) |
| `tool.write` matching a `deny` rule | deny, no approval possible |
| Any write while the turn is tainted by unreviewed external content | `confirm`, even if otherwise allowed |
| Delegation to a service agent whose rights include writes | `confirm` on the first call per session |

Apply in order at card creation and every use, including retries: (1) missing rights, failed
checks or any deny block the action; (2) tainted writes, explicit human-once rules and spent
`once` retries require a fresh `once`, never `session` or managed substitution; (3) ordinary
`confirm` requires a card unless a live matching session or managed grant satisfies every
constraint; (4) allow only within current policy. Tool defaults can tighten, never relax this order.

### 5.9.2 The approval card

One durable row (`approvals`) is the card. Web and Mattermost render the same row. Neither channel
holds state of its own. Fields below are maxima subject to §5.7 on every delivery. For a mixed or unknown
audience withhold protected content and actions; never embed secrets in callbacks. Render the same canonical masked arguments, digest and allowed scope bounds; if a channel truncates decision material offer web review only.

| Field | Content | Shown in web | Shown in Mattermost |
|---|---|---|---|
| `approval_id` | `apr_…` | yes | yes |
| `request_version` | integer, starts at 1, bumped when the agent re-requests with changed parameters | yes | yes |
| Initiator | human principal, agent, `chain_id`, `call_id`, depth | yes | agent and human |
| Target | upstream system, MCP server, tool name and version, resource | yes | yes |
| Arguments | canonical JSON of the call. Fields marked `secret` in the tool schema are masked; long values are truncated with a link | full | first 10 fields, then "open in web" |
| Changes | diff or preview when the tool provides a `preview` operation (rows affected, file diff, message text) | yes | summary line |
| `params_hash` | SHA-256 of canonical arguments | yes (short) | yes (short) |
| `operation_key` | `opk_…` | yes | no |
| Deadline | absolute time and countdown; default `approvals.deadlineMinutes` (30), max 24 h | yes | yes |
| Scope choices | `once` (default), `session` (with its end time), `always` (link to request a managed grant) | all | `once`, `session` |
| Audience | humans allowed to answer (5.9.4) | yes | implicit |
| Rule | the policy rule that required approval | yes | yes |
| State | `pending`, `approved`, `consumed`, `denied`, `expired`, `cancelled`, `superseded` | yes | yes |

### 5.9.3 Scopes

| Scope | Meaning | Bound to | Ends |
|---|---|---|---|
| `once` | one authorization attempt only. A simple "Approve" means `once` | `operation_key`, `params_hash`, `request_version` | consumed by one successful `mutations:authorize`, otherwise expires at deadline |
| `session` | repeated ordinary calls only under §5.9.1; check the frozen resource pattern and argument constraints on every call, never widen on a new hop | §5.4.3 plus agent session ID and approving channel binding | §5.4.4; Mattermost uses the same fixed agent-session end without requiring a browser |
| `always` | not an answer. Choosing it opens a managed grant request (5.10). The current card stays pending until answered `once`, `session` or deny | — | — |

`session` must always show its end time. A card without a computable end time does not offer
`session`.

### 5.9.4 Binding the answer

An answer (`POST /api/v1/approvals/{approval_id}:answer`) carries `decision`
(`approve` or `deny`), `scope`, `request_version`, `params_hash`, and an `Idempotency-Key`. The hub
accepts it only if all of the following hold. Verify external evidence outside SQL (§5.6.1),
then revalidate bindings, versions, groups, link and current policy under the authority and card
locks in one epoch-checked leader transaction. On concurrent change deny or refetch, never commit
from the stale snapshot:

1. the answering identity is verified: a web session, or a Mattermost user linked to `(iss, sub)`.
   The Mattermost action payload is verified with the per-install action secret, and the Mattermost
   user id is resolved to the link;
2. the identity is in the frozen audience and still eligible. Delegation takes precedence:
   only the interactive root human, including for a service target. Otherwise use the personal
   owner, standalone service owner, or team caller plus explicitly policy-listed team admins.
   A credential, assignment or accountable contact adds nobody. Intersect with current policy,
   disclosure rights and §5.4.1; if empty deny, never substitute. BOARD execution has its own
   starter (§7), not the assigning agent's authority; tool consent never accepts a result;
3. the identity is not revoked. Require fresh `IdpStatus` evidence (§5.6); on timeout return
   `idp_unavailable` without a decision. Verify current read and answer rights and the offered
   scope and bound (deny creates no grant). Reject a disallowed channel (`web_only` rejects
   even a signed Mattermost callback, with no state change or grant);
4. `request_version` and `params_hash` match the latest request for the operation, even when the submitted card ID points to a superseded version.
   Persist the logical operation ID across restarts and new idempotency keys. Atomically supersede
   the old card on argument change; reusing the old key with a different hash is a conflict;
5. the card is `pending` and Hub time at the locked update is strictly before the deadline;
6. compare-and-set `state: pending → approved|denied` succeeds. This is the **first valid write
   wins** rule.

Mismatch (4) returns `approval_stale` before state checks. Otherwise (5–6) return
`approval_already_answered` with the actual authorized state (§5.7). Show who, where and when
only for a real decision. Expire a pending overdue card by CAS; never invent a winner.

Approval is not dispatch. In the same epoch-checked `Repo.transaction` as the answer, write the
new state, immutable audit entry and any session grant, then `Oban.insert` the unique gateway
attempt or eligible denial continuation using the same process and Repo (§4.11.4). On insert
failure roll back the answer. The worker reloads the binding; it cannot use queue arguments as
proof of consent. Only a successful online authorization consumes `once`, atomically with the
attempt record. Replaying the answer or losing the grant response cannot mint a second grant.

### 5.9.5 Channels and high-risk cards

A card may be marked `web_only` by policy (`approval.channel = web`) for actions classed high risk
(for example production writes, deletions, payments). Mattermost then shows the card read-only with
an "Open in web" button. The reason is that a messenger account takeover (T14) must not approve
high-risk actions.

Mattermost messages are updated in place after an answer from either channel. If the update fails,
the stale buttons still lead to `approval_already_answered`, because the row decides, not the
message.

### 5.9.6 Timeout and cancellation

Timeout means deny. At the deadline the Oban job `ApprovalExpiry` uses the same locked deadline guard to set `expired`. The checkpoint
continues with `denied: timeout` only if no earlier outcome is unresolved, and a late answer gets `approval_already_answered`. If the turn is
cancelled, the run is revoked, or the operation is superseded by a new `request_version`, the card
goes to `cancelled` or `superseded`. Authorized channels show the state. These changes affect only pending or unused decisions; a consumed card stays consumed.

### 5.9.7 Approval state machine

| From | Event | To | Effect |
|---|---|---|---|
| — | `pending_approval` checkpoint created | `pending` | card rendered to authorized viewers in web, posted only to an eligible Mattermost audience |
| `pending` | valid approve (`once`/`session`) | `approved` | the MCP gateway presents it to `mutations:authorize` and may claim one dispatch after authorization; `session` creates a session-scope grant |
| `pending` | valid deny | `denied` | if resolved, continuation with `denied: human` |
| `pending` | deadline | `expired` | if resolved, continuation with `denied: timeout` |
| `pending` | agent re-requests with different params | `superseded` | new card, `request_version + 1` |
| `pending` | turn cancelled, principal revoked | `cancelled` | continuation suppressed |
| `approved` | gateway's `mutations:authorize` consumes it (`once`) | `consumed` | gateway records the outcome; the continuation carries that result and never executes the call |
| `approved` | params hash mismatch at authorize | stays `approved` | `approval_stale` returned; nothing executed |
| `approved` | a resuming runtime attempts the call | stays `approved` | refused; only the gateway may execute |
| `approved` | unused `once` reaches deadline or is revoked, cancelled or superseded | `expired`, `cancelled` or `superseded` | no dispatch |
| `consumed` | grant lost, pre-send expiry, failover or unknown outcome | `consumed` | never reopen; §4.14 governs the operation, not the old card |
| — | safe retry after consumed `once` | new `pending` card | existing checkpoint, same logical operation, new approval and attempt IDs |

Only for an eligible retry requiring a fresh decision under §4.14, the hub moves the operation to `awaiting_approval` and shows the prior attempt, possible effect
and reason for retry. Increment `request_version` for the new card without changing the key,
argument digest, actor, scope or target. Old buttons cannot authorize it. Even when a leader died
before sending, a spent `once` requires a new decision. For session and managed authority check
that the original grant is still live and covers this exact retry. Every attempt passes current
policy, background checks where applicable, and a new `mutations:authorize`. A retry denial or
expiry stops sending but cannot settle an unknown effect: keep `needs_human` and withhold the
continuation. No automatic retry of an unresolved `none` or `reconcilable` call.

![Approval card](mockups/05-approval.png)

**Screen: approval card in the browser and the same card in a Mattermost thread.**
Role: member answering for their own personal agent; a service agent's owner; a team admin when
listed in the audience.
Actions: approve `once` (default button), approve for `session` (shows its end time), deny, request
`always` (opens the managed grant request), open in web (from Mattermost).
API calls:
- `GET /api/v1/approvals/{approval_id}` (card with arguments, diff, deadline, audience);
- `POST /api/v1/approvals/{approval_id}:answer`
  (`decision`, `scope`, `request_version`, `params_hash`, `Idempotency-Key`);
- `GET /api/v1/approvals?state=pending` (queue);
- `POST /api/v1/grants` with `type=managed` for an `always` request;
- Mattermost buttons call the hub action endpoint `POST /api/v1/channels/mattermost/actions`. That
  endpoint verifies the action secret and maps to the same `:answer` call.
States:
- **Loading:** arguments and target schema load.
- **Empty:** "No approvals waiting".
- **Error/denied:** 403 when the viewer is not in the card's audience. A deadline countdown that
  cannot be confirmed with the hub freezes, and the card is treated as not granted. "Denied by
  timeout" appears when the deadline passed; a late answer does not apply and cannot
  bypass an unresolved operation with a new key. "Already answered in web by <identity> at <time>" appears in the
  other channel.
- **Recovery:** after the hub reconnects, the card is re-read from the row and no answer is re-sent.
  After an expiry a resolved, authorized conversation resumes with a denial notice.

## 5.10 Managed grants (`always`)

A managed grant is a standing permission. It is never created by a click on an approval card. The
`always` choice only creates a request (`state=requested`). The request names the principal, the
agent, the tool, the resource pattern, an optional argument constraint (for example
`rows_affected ≤ 100`), the expiry and a justification.

| State | Next | Who |
|---|---|---|
| `requested` | `active`, `rejected` | steward of the team that owns the tool, or team admin. Never the requester |
| `active` | `expired`, `revoked`, `invalidated` | expiry job; any of: requester, approver, team admin, platform admin; tool schema change |
| `invalidated` | `requested` (renewal) | requester |

`invalidated`: when a tool version changes its input schema or the resource pattern can match new
resource types, all managed grants on it become invalid and must be re-requested. A managed grant
can satisfy ordinary `confirm` (§5.9.1) only for calls whose arguments satisfy its constraint. Every use is
audited with the `grant_id`. The grants page lists all active managed grants with last use, and
each has a revoke button. Managed grants of a revoked principal are revoked by 5.7.1.

## 5.11 Secrets and the vault

### 5.11.1 What is a secret and where it lives

| Secret | Stored | Encrypted by | Readable by | Never in |
|---|---|---|---|---|
| Tool refresh tokens (per human, per connection) | vault table `credentials` | data key per row, wrapped by KEK | hub (to refresh), MCP gateway gets only a per-call access token | pods, jobs, logs, audit, backups in plaintext |
| Team service credentials | vault | same | as above, only for team agents of that team | same |
| IdP refresh tokens (for `oidc_refresh`) | vault | same | hub `IdpStatus` | same |
| Model provider keys | model gateway secret (Kubernetes Secret or external secret) | cluster at rest + KMS where available | model gateway only | hub DB, pods |
| Turn token signing key (ES256) | vault, rotated every 30 days, two keys published at once | KEK | hub (sign), gateways get JWKS | pods |
| Mattermost bot token and action secret | vault | KEK | hub channel adapter | pods |
| Pod credential | issued per wake, stored hashed | — | `agent` container memory and a `0400` file not mounted into `terminal` | `terminal`, logs |
| Hub DB password | Kubernetes Secret mounted only in hub | cluster | hub DB bridge | gateways, agent and compute pods |
| Object store credentials | scoped hub identities only | workload identity or mounted Secret | hub only; separate ordinary, restore, purge and probe roles | gateways, agent and compute pods, browsers |

### 5.11.2 Envelope encryption

The vault is a set of PostgreSQL tables encrypted with OTP crypto and a Kumoren key
provider (own, no reference). Each row has a random 256-bit data key (AES-256-GCM). The data key is
wrapped by the key encryption key (KEK) and stored with the row along with `kek_id`.

KEK providers:

| Provider | Use |
|---|---|
| `kms` | company KMS (AWS KMS, GCP KMS, Azure Key Vault, HashiCorp Vault Transit) through an fixed, authenticated HTTP client; the KEK never leaves the KMS |
| `secret` | KEK in a Kubernetes Secret mounted only into the hub; allowed in trial and small installs; install check warns |

Rotation: a new KEK is added, new rows use it, and the Oban job `VaultRewrap` rewraps old data
keys in batches. The old KEK stays available for unwrap until no live row, retained backup or
recoverable WAL chain references it; zero live rows alone is not sufficient. Backups contain wrapped
keys only. Restoring needs KMS access, which is a separate permission documented in
[13-operations-and-recovery.md](13-operations-and-recovery.md) (ADR-0029).

### 5.11.3 Materialisation

Tool credentials cross into Z2 only through `POST /internal/v1/credentials:materialize`. The call
requires current read authorization plus a scoped turn, job or exchanged user token (ordinary read) or `probe_id` (out-of-turn
reconciliation), or a winning online dispatch claim using the mutation grant for writes (§4.14).
For a credentialed request it returns an access token for one
upstream call, plus the upstream's own expiry. The MCP gateway does not cache it beyond that call.
The hub serializes refresh by connection and fences rotated versions as in §5.6.1. Confirmed
current `invalid_grant` requires reconnect (`reauthorization_required`). On transient 5xx return
`upstream_error` without disconnecting or issuing credentials; block uncertain rotation until
reconciled. Never retry an effect to repair authentication.

### 5.11.4 Logs and audit masking

Every log line and audit event passes a redactor. The redactor removes fields marked `secret` in
tool schemas, values that match known token formats (JWT, bearer, provider key prefixes) and
anything under the keys `authorization`, `cookie`, `password`, `token` and `secret`. The audit
stores identifiers and hashes, not content (`content: none`). Arguments of a mutation are stored as
`params_hash` plus masked arguments. The unmasked canonical arguments are kept in the approval row
for the approval's retention period only (`approvals.argumentsRetentionDays`, default 30).

## 5.12 Audit and break-glass

The audit stream is an append-only table in the hub database. Its fields follow
[../architecture.md#81-logs](../architecture.md#81-logs): `event_id` (UUIDv7), `time`, `actor_type`,
`actor`, `on_behalf_of`, `action`, `resource`, `decision`, `rule_id`, `chain_id`, `parent_call_id`,
`call_id`, `operation_key`, `params_hash`, `grant_id`, `approval_id`, `idp_check` and `hub_epoch`.
Each row also carries `prev_hash`, the SHA-256 of the previous row in its partition, which forms a
hash chain. Serialize appends by partition with a transaction advisory lock through commit; read the committed head after locking, never order by UUID. The hub's database role has `INSERT` and `SELECT` only. Retention is a setting
(`audit.retention`), not a promise.

Before a protected decision durably append a masked attempt with correlation ID. Commit success
and its audit together (§5.9.4); after rollback or denial append a distinct failure in a fresh
transaction. Reconcile unmatched attempts against committed evidence after crash, leaving unknown
explicit. Audit outage blocks protected admission, not Stop or revocation (§5.7.1 deny journal).
Never log a rolled-back grant as issued.

Events that must be written (non-exhaustive minimum): every `Authorizer` decision including
denials; every approval transition; every grant transition; every `IdpStatus` call made for a
background start with its result; every revocation; every break-glass open, query, export and
close; every vault rewrap and key rotation; every change of roles or group mappings.

Break-glass: an auditor requests `audit.break_glass` or `memory.read_foreign` with a reason, a
subject and a duration (max 2 h). A break-glass approver who is not the requester approves. The
session `bg_…` is visible to the subject. The subject is notified at open, unless the request is
marked `legal_hold` by two distinct non-requesting break-glass approvers; legal holds are listed for platform admins. Every query in
the session is audited with the reason. Break-glass never reveals vault contents.

![Audit](mockups/19-audit.png)

**Screen: audit log.**
Role: security auditor. A team admin sees the same screen limited to their team's events. During
break-glass the auditor sees the subject's unmasked fields allowed by the session.
Actions: search by `chain_id`, actor, decision (allow/deny/all), action, time window; open a chain;
open and end break-glass; export the current query as signed JSONL.
API calls:
- `GET /api/v1/audit/events?chain_id=…&actor=…&decision=…&from=…&to=…&after=…&limit=…`;
- `GET /api/v1/audit/chains/{chain_id}`;
- `POST /api/v1/audit/break-glass` (`subject`, `reason`, `duration_s`) and
  `POST /api/v1/audit/break-glass/{bg_id}:approve`, `POST /api/v1/audit/break-glass/{bg_id}:end`;
- `POST /api/v1/audit/exports` (query, `Idempotency-Key`) → `GET /api/v1/audit/exports/{export_id}`.
States:
- **Loading:** shown while the audit stream is queried for the chain.
- **Empty:** "No events match" with the active filters listed.
- **Error/denied:** 403 when the chain belongs to another team and the viewer is not its auditor or
  admin. When the audit stream lags, a banner shows the watermark time, and the results may be
  incomplete.
- **Recovery:** when break-glass ends at expiry, the session closes and its reason stays in the log.
  Masking is applied at read time, and exports use the same masking and are themselves audited.

## 5.13 Failure modes

| Failure | Detection | Behaviour | Operator action |
|---|---|---|---|
| IdP unreachable | `IdpStatus` timeout, `health()` | browser shell only after §5.5.1 freshness expires; background deferred (5.6.3); new logins fail | restore IdP; deferred runs drain automatically |
| `IdpStatus` misconfigured after upgrade | postflight, `misconfigured` | background disabled; banner | fix values, rerun postflight |
| KMS unreachable | vault unwrap errors | new tool calls needing credentials fail with `credential_unavailable`; reads of cached access tokens do not exist by design | restore KMS; no data loss |
| Signing key compromised | operator decision | rotate with `kumoren keys rotate --revoke-old`; block all tokens of that key online immediately; reissue only per §5.4.4 | investigate audit by key id |
| Mattermost action secret leaked | operator decision | rotate secret; cards answered from Mattermost fail until the adapter reloads (≤ 1 min) | rotate in vault |
| Two channels answer at once | CAS on the approval row | one wins; the other gets `approval_already_answered` | none |
| Hub failover during an answer | epoch check | the answer either committed before the epoch change or returns `stale_epoch` and the client retries with the same `Idempotency-Key` | none |
| Service agent owner leaves | `IdpStatus` or group change | agent `orphaned`, schedules stop | team admin assigns new owner |

## 5.14 Acceptance

1. With a test IdP: disable a user who has two schedules, one running job and one pending approval.
   Within one turn token lifetime of detection local work stops; no new claim succeeds after revocation. The schedules show
   `cancelled` with reason `principal_revoked`. Offline grants show `revoked`. The job is cancelled.
   The approval shows `cancelled`. The audit contains `principal.revoked` and each derived
   transition.
2. With the IdP blocked by a network policy, a scheduled run goes `deferred` and does not start.
   On timely recovery and valid rights, it starts. After `background.idpDeferMax` without the IdP, it is `skipped`
   and the owner is notified. At no point does a run start without a fresh `active` result.
3. With no `IdpStatus` adapter configured, the schedule and offline grant creation APIs return
   `background_disabled` and the UI disables their buttons. Interactive chat works.
4. With an `oidc_refresh` adapter against an IdP that does not revoke refresh tokens on disable,
   the postflight fails with `adapter_does_not_detect_disable` and background stays disabled.
5. Disabling the owner of a service agent moves the agent to `suspended`. Its next scheduled run
   returns `principal_revoked` with `owner_revoked`. Assigning and accepting a new owner permits
   scheduling only after a valid new grant, and old grants are not transferred.
6. Removing a member from a team's IdP group revokes their grants on that team's resources at the
   next session refresh or background check, and team tool mutations return `forbidden`.
7. One approval card is answered "approve" in Mattermost and "deny" in the web within 100 ms. Exactly
   one decision is stored. The other channel shows "already answered" with the winner's identity
   and time, and for a healthy receiver and unchanged rights, one or zero upstream calls happen accordingly.
8. After approval, changing one argument yields `approval_stale` at `mutations:authorize`, and no
   upstream call is made.
9. An unanswered card expires at its deadline, and an eligible resolved turn receives `denied: timeout`. A later
   click returns `approval_already_answered`.
10. A Mattermost user not linked to an identity in the card's audience receives 403, and the card
    stays pending.
11. `session` scope stops applying at its displayed end time. `always` never becomes active without
    a second human, and the requester's own approval returns `self_approval_forbidden`.
12. Approving a tool call on a task does not change the task's acceptance state.
13. Database dump inspection finds no plaintext refresh token, provider key or signing key. Logs of
    a full test run contain no value matching the redactor's token patterns.
14. A break-glass session cannot be approved by its requester, expires on time, is visible to the
    subject, and every query in it appears in the audit with the reason.
15. Updating an audit row with the hub's database role fails. Recomputing the hash chain over an
    exported range matches.
16. A team agent has no personal owner; its required accountable admin contact gets no implicit
    read, write, approval or memory grant, and is not in the approval audience unless policy lists
    it. Losing the contact's role requires naming another team admin and does not orphan the agent;
    scheduled work runs only under a checked team grant.
17. An approved call is executed only by the MCP gateway. A resuming runtime cannot present the
    approval or execute the call, and one authorization allows at most one send.

18. AT-B14: after `once` consumption kill the leader before dispatch claim and after an accepted
    keyed send with lost response. Old decisions produce zero further sends. With a fresh decision
    expect one and two total sends respectively, each with one effect. Denial, stale version,
    expired session, revoked managed grant or changed parameters cause zero further sends.
19. Pause before and after claim, revoke, switch leaders and release the sender. Before: zero
    sends. After: account for the possible effect, no second permission; a strict receiver rejects
    the stale epoch. Repeat on an open connection and beyond the send deadline.
20. Commit at a receiver with an independent database and lose its ACK; remove write only, group membership with a live team credential, then
    disable the actor in separate fixtures. Cross probe allowed/denied with display allowed/denied.
    Count zero forbidden receiver reads, zero leaks via old links, API, conflict responses or SSE,
    no replay or unauthorized resume. A permitted positive receipt settles without another send;
    an empty search does not. Repeat through §13 restore, including a point before intent creation.
21. Validate every approval transition and guard against §5.9.7, including `consumed`. Race web
    and Mattermost with expiry, stale versions, altered hash, wrong scope and a revoked approver.
    Only one valid decision can commit; invalid inputs produce no grant or dispatch. Exercise
    both schedule variants, rollback and occurrence replay under WS-02 and WS-03 (§19).
22. Run a 15-minute turn through multiple rotations; lose a refresh ACK and reject the old JWT.
    Revoke during a job with a valid token and disconnected poll: no further reads, sends or spend.
    Block IdP beyond browser freshness: no model request, old result or write. Reject status-only adapters.
23. Race two starts with rotating refresh, then lose a rotation reply: no false principal revoke,
    stale reuse or unchecked start. Remove a group between fetch and answer: no grant or dispatch.
24. Try managed and session grants against tainted writes and spent once: fresh card required.
    Exercise delegated service approval, MM-only session expiry, unlink and group loss. Fail
    `Oban.insert` during concurrent answers: no phantom success, durable attempt and failure,
    one verifiable chain. A second signature from the same legal-hold approver fails.

## 5.15 Decision records

- [ADR-0005: Access layer and policy engine](../adr/0005-access-layer-and-policy-engine.md): OIDC identity key, own RBAC behind `Authorizer`, Cedar optional.
- [ADR-0018: Gleam hub](../adr/0018-hub-and-ui-elixir-liveview.md): accepted. The slice checks SSE reconnect without re-sending an approval. Its UI part is superseded by [ADR-0036](../adr/0036-web-ui-vue-nuxt-pinia.md) (Vue/Nuxt/Pinia SPA, cookie session with CSRF token).
- [ADR-0019: Review items and v1 guards](../adr/0019-review-items-and-v1-guards.md): taint and guards.
- [ADR-0021: Fully open source](../adr/0021-fully-open-source.md): SCIM and Cedar integration are open source.
- [ADR-0022: Background start check and revocation](../adr/0022-background-start-check-and-revocation.md): **new**, closes review B01.
- [ADR-0023: Synchronous delegation v1](../adr/0023-synchronous-delegation-v1.md): rights intersection per hop.
- [ADR-0024: Private team-agent state, single steward, derived-data ACL](../adr/0024-private-team-agent-state-single-steward.md): group changes on derived data.
- [ADR-0026: Hub leadership, sessions and epoch-checked mutations](../adr/0026-hub-leadership-sessions-epoch.md): epoch checks on answers and revocation.
- [ADR-0029: Backup and restore topology](../adr/0029-backup-and-restore-topology.md): key access for restore.
- [ADR-0034: Approval card and scopes](../adr/0034-approval-card-and-scopes.md): **new**, closes review B14.
