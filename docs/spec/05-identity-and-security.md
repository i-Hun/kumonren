# 5. Identity and security

## 5.1 Building blocks and provenance

See [§3.2](03-components.md#32-full-provenance-table).

## 5.2 Threat model

Zones: [§4.2](04-planes-and-contracts.md#42-planes-and-trust-zones). Threats T1–T14 (T6 per-hop intersection, depth ≤ 2; T7 stale groups ≤ 15 min; T9 split brain [§4.12](04-planes-and-contracts.md#412-epoch-checked-mutations)) are tested in 5.14. Out of scope: compromised Kubernetes or IdP, side channels, malicious model endpoints.

## 5.3 Principals

Audit records principal and actor (`actor_type`, `on_behalf_of`). Human `(iss, sub)`; personal, team and service agents (service: one named human owner, checked every start); pod (`pod_` per wake); gateway (mTLS); break-glass session (`bg_`). Agents hold no rights of their own; a service agent's rights are a subset of its owner's current rights at grant time and at every background start. Access needs ≥ 1 current assignment (IdP group or hub-managed); removing the last one ends access by the 5.7 revocation path. E-mail never keys grants; passwords only in single-node trial.

## 5.4 Roles and grants

### 5.4.1 Roles

Team roles come from IdP groups (`team_group_mappings`: `team_id`, `group_claim_value`, `role`) or audited hub-managed assignments. Platform admin: configuration only, never content or approving for others. Auditor: masked audit, break-glass requests; break-glass approver: others' requests. Team admin: own team only. Review roles: [§8.6.1](08-memory-and-knowledge.md#861-the-steward). Member: own agent, team agents, own approvals. Self-approval → `self_approval_forbidden`, except `once`/`session` by the interactive root human.

### 5.4.2 Actions

`Authorizer` checks `(principal, actor, action, resource, context)`: default deny, `forbid` beats `permit`, no implication, audited with `rule_id`. UI, HTTP and MCP use the same action. v1 actions (`ns.action`):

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

Archives need `data.export` (+`memory.export`), erasure `data.erase` (§8.11). Token scopes are ceilings; mutations go through [§4.8](04-planes-and-contracts.md#48-gateway-api-and-turn-token).

### 5.4.3 Grant types

Fields: `grant_id`, `type`, `principal`, `agent_id`, `actions`, `resources`, `issued_by`, `issued_at`, `expires_at`, `revoked_at`, `revoked_reason`, `version`. Every use rechecks both principals; no grant survives issuer revocation; offline writes need `offline_write_allowed`.

### 5.4.4 Authority lifetimes

Turn JWT per hop 1–5 min, renewed only by live heartbeat ([§4.5.2](04-planes-and-contracts.md#452-rules)); job token ≤ job deadline, 24 h; MCP selector 60 s; mutation grant and probe 30 s; `session` approval ≤ 8 h; step-up (every `step_up` permission) `auth_time` ≤ 300 s, single use, else `reauth_required`; offline grant `grants.offline.maxDays` 7 (≤ 30); managed `grants.managed.maxDays` 90; wake view 5 min, export handle 10 min; external MCP user exchange: turn JWT window, capped by caller credential, ends on logout, unlink or PAT revocation. Issue, renewal, protected reads (incl. ranges), reservation, authorization and claims validate online; deny on unknown; reissue never widens. JWKS, cache and long poll are not permits. No new admission after a revocation commits, even on existing connections. Never grant a job storage prefix, only exact authenticated method/object handles ([§10.11](10-models-and-compute.md)).

## 5.5 Sessions and group changes

### 5.5.1 Web and messenger sessions

Browser cookie (`HttpOnly`, `Secure`, `SameSite=Lax`): idle 30 min, `session.absoluteHours` 10, refresh ≤ 15 min rereads groups and pushes `session.changed` to open UI streams; ordinary interaction, incl. heartbeat and model use, needs identity and group evidence < 15 min old, else fresh verification or suspend. PAT ≤ 90 days. Mattermost link re-resolved per action. Logout, Stop always work.

### 5.5.2 Group changes

No SCIM. Groups are read at refresh, background start, "sync now" and the §8.5 sweep; changes emit `principal.groups_changed`. Removal: team-scope turns get `forbidden`, team grants revoked, schedules suspended (`group_removed`), service agents of a leaving owner suspended, held decisions requeued.

## 5.6 IdpStatus adapter and the background start check

### 5.6.1 The adapter interface

- `status(iss, sub)` → `Active(groups)`, `Disabled`, `NotFound`, or `Timeout`, `Unavailable`, `ReauthenticationRequired`, `Misconfigured`; `idp.status.timeoutMs` 3000. `health()` 5000 ms.
- Typed Gleam interface: `status(principal)` → `Result(Status, StatusError)` with `Active(groups, checked_at)`, `Disabled(reason)`, `NotFound`; `health()` → `Result(Nil, StatusError)`, timeout 5,000 ms.
- Adapters: `oidc_refresh` (must pass the disable test), `keycloak_admin`, `http_webhook` (`POST` `iss`, `sub` over mTLS → `{status, groups}`).
- Refresh is single-flight per `(iss, sub)`; only confirmed disable revokes.
- Cache `idp.status.cacheSeconds` 60 (≤ 300) never serves background starts, approvals, probes or effect claims; fail closed.

### 5.6.2 Where the check runs

`background_start.check` precedes scheduled runs, scheduled cards and Planner auto-start, retries, continuations, every human in a delegation chain and messenger-triggered wakes. CI forbids bypassing it.

### 5.6.3 Decision table

|Result|Action|Run|
|---|---|---|
|`active`|start; changed groups: apply 5.5.2 in the same transaction, re-evaluate scopes, else `skipped` with `scope_lost` (owner notified)|`running`/`skipped`|
|`disabled`/`not_found`|no start; revocation 5.7, all grants of the principal revoked; notify team admin and owner|`cancelled`|
|`error: reauthentication_required` (`reauthentication_required`)|no start, no automatic refresh retry; block dependent authority until fresh verification|`skipped`|
|`error: timeout` or `unavailable` (`timeout`)|defer 1, 2, 4… min up to `background.idpDeferMax` (6 h), then `skipped`; owner notified after the first deferral of a run older than 30 min; alert `KumorenIdpStatusUnavailable`|`deferred` → `skipped`|
|`error: misconfigured` (`misconfigured`)|background disabled platform-wide until fixed; critical admin alert|`deferred`|

Never start from cache.

### 5.6.4 Install-time check and "no adapter"

Postflight (install and upgrade) calls `health()` and `status()` for a dedicated allowlisted synthetic principal, restored in `finally`; never disable a real user. No adapter or failed `health()` → `background.enabled=false`; failed disable test → same, `adapter_does_not_detect_disable`; all pass → `background.enabled=true`. Chat still works. The leader rechecks every 5 min; three failures defer. Health alone cannot clear a failed disable test.

### 5.6.5 Service and team agents: ownership

`owner_state`: `owned` → `orphaned` (owner lost; starts return `principal_revoked` with `reason=owner_revoked` (`owner_revoked`)) → `pending_owner_acceptance` → `owned`; `retired` terminal. Not `owned` → suspended; grants never transfer. Team agents have an `accountable_admin_principal` with no implicit rights.

## 5.7 Revocation

Confirmed disable or platform block revokes the principal; narrower removals block only the affected scope.

### 5.7.1 Principal revocation sequence

Serialized via the [§13](13-operations-and-recovery.md) deny journal, in one epoch-guarded transaction: set `principals.state = revoked`, `revoked_at`, `revoked_reason`, bump `principals.version`; revoke all grants (`revoked_reason=principal_revoked`); revoke connections and refresh tokens; cancel background runs and owned service agents; cancel checkpoints and jobs; remove revoked approvers, never substitute an admin; end web sessions and PATs; write `principal.revoked` to audit and outbox. Claimed sends reconcile per [§4.14](04-planes-and-contracts.md#414-reconciliation-on-unknown-outcome); every projection rechecks viewer rights.

### 5.7.2 Time bounds

Browser: §5.5.1 freshness. Background: one turn token lifetime after detection. Grant or link revocation: immediate.

### 5.7.3 Not revocable

Delivered messages, performed mutations, downloads, read memory.

## 5.8 Offline grants and schedules

![Schedules and offline grants](mockups/12-schedules.png)

- API: `/api/v1/agents/{id}/schedules` (GET: `target`, `next_run_at`, `last_result`, `state`; POST: `cron`, `instruction`, `timezone`, `target`, `Idempotency-Key`), `/api/v1/schedules/{id}:run|:disable|:enable` (`POST /api/v1/schedules/{schedule_id}:run`), `GET /api/v1/grants?type=offline&agent_id=…`, `POST /api/v1/grants` (`type=offline`, `actions`, `resources`, `expires_at`; `/api/v1/grants`), `POST /api/v1/grants/{grant_id}:revoke`.
- `target.kind` is exactly `job` (pinned `job_spec` template without `idempotency_key`, one job) or `card` (`card_template`: title, priority, dependencies, earliest start, launch mode `manual`/`automatic`; one private Planner card, no job, wake, session or charge); else reject.
- Occurrence key `(schedule_id, intended_at_utc)`; intent, audit and queue insert commit together ([§4.11.4](04-planes-and-contracts.md#4114-oban-under-leadership)).
- Skip nonexistent local times; a repeated local time uses its first instant only.
- States: `scheduled`, `checking`, `deferred`, `running`, `succeeded`, `failed`, `skipped`, `cancelled`. Transitions: `scheduled → checking → running → succeeded | failed`; `checking → deferred → checking`, `checking → skipped`, `deferred → skipped`, `scheduled | checking | deferred | running → cancelled`; each audited with cause and `IdpStatus` result; for `card`, success = card created.

## 5.9 Approvals

Approval lets one tool operation run ([ADR-0034](../adr/0034-approval-card-and-scopes.md)); it never accepts a task result.

### 5.9.1 When an approval is required

Defaults: reads allow; personal writes allow; team writes, tainted writes and first write-capable delegation per session `confirm`; `deny` blocks. Tainted writes and spent `once` need a fresh `once`, never `session` or managed substitution.

### 5.9.2 The approval card

One `approvals` row is the card and decision record for web and Mattermost; channels hold no state. It shows `approval_id`, `request_version`, initiator, target, masked arguments, diff, `params_hash`, deadline (`approvals.deadlineMinutes` 30, ≤ 24 h), audience, rule and state. `secret`-marked fields are masked; Mattermost shows the first 10 fields, then "open in web". Scopes: `once` or a bounded `session`; `always` is a separate managed grant request (5.10).

### 5.9.3 Scopes

`once` (default): one successful authorize. `session`: frozen resource pattern and argument constraints checked on every call, never widened, until its shown end; a card without a computable end time does not offer `session`. `always`: opens a 5.10 request.

### 5.9.4 Binding the answer

`POST /api/v1/approvals/{approval_id}:answer` (`POST /api/v1/approvals/{id}:answer`; `decision`, `scope`, `request_version`, `params_hash`, `Idempotency-Key`) commits only if: verified identity; in frozen audience, never substituted; fresh `IdpStatus` (else `idp_unavailable`); version and hash match (else `approval_stale` first); card `pending` before deadline; CAS `state: pending → approved|denied` wins (else `approval_already_answered`). Answer, audit and gateway `Oban.insert` commit together. Card: `GET /api/v1/approvals/{approval_id}`; queue: `GET /api/v1/approvals?state=pending`; `always` request: `POST /api/v1/grants` with `type=managed`. Mattermost buttons call `POST /api/v1/channels/mattermost/actions`, which verifies the action secret (reloaded ≤ 1 min after rotation) and maps to `:answer`.

### 5.9.5 Channels and high-risk cards

`approval.channel = web` makes a card `web_only`; Mattermost shows it read-only.

### 5.9.6 Timeout and cancellation

Timeout is deny: Oban `ApprovalExpiry` sets `expired` under the locked deadline guard; continuation gets `denied: timeout` (valid deny → `denied: human`). Cancel or new `request_version` → `cancelled`/`superseded`.

### 5.9.7 Approval state machine

`pending` → `approved`, `denied`, `expired`, `superseded`, `cancelled`; `approved` → `consumed` only by gateway authorize. `consumed` never reopens; a retry needs a new card (`request_version + 1`).

![Approval card](mockups/05-approval.png)

## 5.10 Managed grants (`always`)

`always` only creates a request (`state=requested`) naming principal, agent, tool, resource pattern, optional argument constraint, expiry, justification. `requested → active|rejected` by a steward or team admin, never the requester; `active → expired|revoked|invalidated` on schema change. Uses are audited with `grant_id`.

## 5.11 Secrets and the vault

### 5.11.1 What is a secret and where it lives

Refresh tokens, signing keys (30-day rotation) and Mattermost secrets live in the vault; provider keys only in the model gateway; DB and object store credentials only in the hub. None reach pods, logs or plaintext backups. Pod credential: `agent` memory and a `0400` file not mounted into `terminal`.

### 5.11.2 Envelope encryption

Per-row random 256-bit AES-256-GCM data key wrapped by a KEK, stored with `kek_id` (`kms` or `secret`; `secret` makes the install check warn); `VaultRewrap` rotates; the old KEK stays until no live row, retained backup or recoverable WAL chain references it ([ADR-0029](../adr/0029-backup-and-restore-topology.md)).

### 5.11.3 Materialisation

`credentials:materialize` returns one call's token under current authorization; `invalid_grant` → `reauthorization_required`.

### 5.11.4 Logs and audit masking

A redactor strips `secret` schema fields, token formats (JWT, bearer, provider key prefixes) and keys `authorization`, `cookie`, `password`, `token`, `secret`. Audit stores identifiers and hashes, not content (`content: none`): `params_hash` and masked arguments; raw ones live `approvals.argumentsRetentionDays` (30).

## 5.12 Audit and break-glass

Append-only; fields `event_id`, `time`, `actor_type`, `actor`, `on_behalf_of`, `action`, `resource`, `decision`, `rule_id`, `chain_id`, `parent_call_id`, `call_id`, `operation_key`, `params_hash`, `grant_id`, `approval_id`, `idp_check`, `hub_epoch`; hash-chained (`prev_hash`); hub role `INSERT`/`SELECT` only. Audit outage blocks protected admission, not Stop or revocation. Break-glass: reason, ≤ 2 h, another approver, visible to the subject unless `legal_hold` (two distinct non-requesting break-glass approvers), queries audited, no vault access. API: `GET /api/v1/audit/events` (`chain_id`, `actor`, `decision`, `from`, `to`, `after`, `limit`), `GET /api/v1/audit/chains/{chain_id}`, `POST /api/v1/audit/break-glass` (`subject`, `reason`, `duration_s`; + `:approve`, `:end`: `POST /api/v1/audit/break-glass/{bg_id}:approve`, `POST /api/v1/audit/break-glass/{bg_id}:end`), `POST /api/v1/audit/exports` (signed JSONL) → `GET /api/v1/audit/exports/{export_id}`.

![Audit](mockups/19-audit.png)

## 5.13 Failure modes

IdP down → defer; KMS down → `credential_unavailable`; key leak → `kumoren keys rotate --revoke-old`; failover mid-answer → `stale_epoch`.

## 5.14 Acceptance

1. Disable a user with two schedules, a running job, a pending approval: within one token lifetime work stops, no new claim; schedules `cancelled` (`principal_revoked`), offline grants `revoked`, job and approval cancelled; audit has `principal.revoked` and each derived transition.
2. IdP blocked: run `deferred`; recovers in time → starts; after `background.idpDeferMax` → `skipped`, owner notified; never starts without fresh `active`.
3. No adapter: schedule and offline-grant APIs → `background_disabled`, buttons disabled; chat works.
4. Non-revoking `oidc_refresh` IdP: postflight `adapter_does_not_detect_disable`, background stays off.
5. Owner disabled: service agent `suspended`, next run `principal_revoked`/`owner_revoked`; new owner schedules only after a new grant; old grants not transferred.
6. Team group removal: grants revoked at next refresh or check; team mutations `forbidden`.
7. Approve in Mattermost and deny in web within 100 ms: one decision; the other channel shows "already answered" with winner and time; one or zero upstream calls accordingly.
8. Changed argument after approval: `approval_stale` at `mutations:authorize`, no upstream call.
9. Expired card: turn gets `denied: timeout`; later click `approval_already_answered`.
10. Mattermost user not in the audience: 403, card stays pending.
11. `session` stops at its shown end; `always` needs a second human; own approval `self_approval_forbidden`.
12. Approving a tool call does not change task acceptance.
13. DB dump: no plaintext refresh token, provider or signing key; test-run logs match no redactor pattern.
14. Break-glass: not approvable by requester, expires on time, visible to subject, every query audited with reason.
15. Hub role `UPDATE` on audit fails; recomputed hash chain over an export matches.
16. Team agent: accountable admin gets no implicit read, write, approval or memory grant, not in audience unless listed; losing the role requires naming another admin, no orphaning; scheduled work only under a checked team grant.
17. Only the MCP gateway executes an approved call; a resuming runtime cannot present or execute it; one authorization ≤ one send.
18. AT-B14: after `once` consumption kill the leader before claim and after a keyed send with lost response: old decisions 0 further sends; fresh decision → 1 and 2 total sends, one effect each; denial, stale version, expired session, revoked managed grant or changed params → 0.
19. Pause before/after claim, revoke, switch leader, release: before 0 sends; after no second permit, strict receiver rejects stale epoch; repeat on open connection and past send deadline.
20. Receiver commit with lost ACK; remove write, group with live team credential, disable actor; cross probe/display allowed/denied: 0 forbidden reads, 0 leaks (links, API, conflicts, SSE), no unauthorized replay; positive receipt settles without resend, empty search does not; repeat through §13 restore incl. before intent creation.
21. Every §5.9.7 transition incl. `consumed`; race web/Mattermost with expiry, stale version, altered hash, wrong scope, revoked approver: one valid decision, invalid inputs no grant or dispatch; both schedule variants, rollback, occurrence replay under WS-02/WS-03 ([§19](19-workspace.md)).
22. 15-min turn through rotations; lost refresh ACK → old JWT rejected; revoke during job with valid token and disconnected poll: no further reads, sends or spend; IdP blocked past browser freshness: no model request, old result or write; status-only adapters rejected.
23. Two starts racing a rotating refresh, lost rotation reply: no false revoke, stale reuse or unchecked start; group removed between fetch and answer: no grant or dispatch.
24. Managed/session grants vs tainted writes and spent `once`: fresh card; delegated service approval, MM-only session expiry, unlink, group loss; `Oban.insert` fails during concurrent answers: no phantom success, durable attempt and failure, one verifiable chain; a second signature from the same legal-hold approver fails.

## 5.15 Decision records

[ADR-0005](../adr/0005-access-layer-and-policy-engine.md), [ADR-0019](../adr/0019-review-items-and-v1-guards.md), [ADR-0022](../adr/0022-background-start-check-and-revocation.md), [ADR-0023](../adr/0023-synchronous-delegation-v1.md), [ADR-0024](../adr/0024-private-team-agent-state-single-steward.md), [ADR-0026](../adr/0026-hub-leadership-sessions-epoch.md), [ADR-0029](../adr/0029-backup-and-restore-topology.md), [ADR-0034](../adr/0034-approval-card-and-scopes.md), [ADR-0036](../adr/0036-web-ui-vue-nuxt-pinia.md).
