# 5. Identity and security

## 5.1 Building blocks and provenance

See [§3.2](03-components.md#32-full-provenance-table).

## 5.2 Threat model

Zones: [§4.2](04-planes-and-contracts.md#42-planes-and-trust-zones). Threats T1–T14 (T6 per-hop intersection, depth ≤ 2; T7 stale groups ≤ 15 min; T9 split brain [§4.12](04-planes-and-contracts.md#412-epoch-checked-mutations)) are tested in 5.14. Out of scope: compromised Kubernetes or IdP, side channels, malicious model endpoints.

## 5.3 Principals

Human `(iss, sub)`; personal, team and service agents (service: one named human owner, checked every start); pod (`pod_` per wake); gateway (mTLS); break-glass session (`bg_`). Agents hold no rights of their own; a service agent is capped by its owner. E-mail never keys grants; passwords only in single-node trial.

## 5.4 Roles and grants

### 5.4.1 Roles

Team roles come from IdP groups (`team_group_mappings`) or audited hub-managed assignments. Platform admin: configuration only, never content or approving for others. Auditor: masked audit, break-glass requests; break-glass approver: others' requests. Team admin: own team only. Review roles: [§8.6.1](08-memory-and-knowledge.md#861-the-steward). Member: own agent, team agents, own approvals. Self-approval → `self_approval_forbidden`, except `once`/`session` by the interactive root human.

### 5.4.2 Actions

`Authorizer` checks `(principal, actor, action, resource, context)`: default deny, `forbid` beats `permit`, no implication, audited with `rule_id`. UI, HTTP and MCP use the same action. v1 actions (`ns.action`): task read, create, assign, comment, set_status, attach_artifact, return_result, review, run, edit; session create; data export, erase; turn create, cancel; model select; chain read; skill publish; registry read, upload, publish, pin, attest; credential connect, revoke; team manage; quota read, manage; platform manage; runtime rollout, pin; knowledge read, draft, publish; agent read, list, chat, configure, schedule, delegate, suspend; tool read, write; memory read, retain, propose, approve, forget, export, read_foreign; job submit, cancel, read; compute priority.high; grant offline.issue, managed.request, managed.approve, revoke; approval read, answer; schedule read, write; planner read, create, start; workspace read, control, handoff, publish; admin config, team, model, runtime; audit read, export, break_glass. Archives need `data.export` (+`memory.export`), erasure `data.erase` (§8.11). Token scopes are ceilings; mutations go through [§4.8](04-planes-and-contracts.md#48-gateway-api-and-turn-token).

### 5.4.3 Grant types

Fields: `grant_id`, `type`, `principal`, `agent_id`, `actions`, `resources`, `issued_by`, `issued_at`, `expires_at`, `revoked_at`, `revoked_reason`, `version`. Every use rechecks both principals; no grant survives issuer revocation; offline writes need `offline_write_allowed`.

### 5.4.4 Authority lifetimes

Turn JWT per hop 1–5 min, renewed only by live heartbeat ([§4.5.2](04-planes-and-contracts.md#452-rules)); job token ≤ job deadline, 24 h; MCP selector 60 s; mutation grant and probe 30 s; `session` approval ≤ 8 h; step-up `auth_time` ≤ 300 s, single use, else `reauth_required`; offline grant `grants.offline.maxDays` 7 (≤ 30); managed `grants.managed.maxDays` 90; wake view 5 min, export handle 10 min. Issue, renewal, protected reads and claims validate online; deny on unknown; reissue never widens.

## 5.5 Sessions and group changes

### 5.5.1 Web and messenger sessions

Browser cookie (`HttpOnly`, `Secure`, `SameSite=Lax`): idle 30 min, `session.absoluteHours` 10, refresh ≤ 15 min rereads groups. PAT ≤ 90 days. Mattermost link re-resolved per action. Logout, Stop always work.

### 5.5.2 Group changes

No SCIM. Groups are read at refresh, background start, "sync now" and the §8.5 sweep; changes emit `principal.groups_changed`. Removal: team-scope turns get `forbidden`, team grants revoked, schedules suspended (`group_removed`), service agents of a leaving owner suspended, held decisions requeued.

## 5.6 IdpStatus adapter and the background start check

### 5.6.1 The adapter interface

- `status(iss, sub)` → `Active(groups)`, `Disabled`, `NotFound`, or `Timeout`, `Unavailable`, `ReauthenticationRequired`, `Misconfigured`; `idp.status.timeoutMs` 3000. `health()` 5000 ms.
- Adapters: `oidc_refresh` (must pass the disable test), `keycloak_admin`, `http_webhook`.
- Refresh is single-flight per `(iss, sub)`; only confirmed disable revokes.
- Cache `idp.status.cacheSeconds` 60 (≤ 300) never serves background starts, approvals, probes or effect claims; fail closed.

### 5.6.2 Where the check runs

`background_start.check` precedes scheduled runs, scheduled cards and Planner auto-start, retries, continuations, every human in a delegation chain and messenger-triggered wakes. CI forbids bypassing it.

### 5.6.3 Decision table

`active` → start (changed groups: apply 5.5.2, maybe `skipped`); `disabled`/`not_found` → `cancelled` and 5.7; `reauthentication_required` → `skipped`; `timeout`/`unavailable` → `deferred` 1, 2, 4… min up to `background.idpDeferMax` (6 h), then `skipped`, alert `KumorenIdpStatusUnavailable`; `misconfigured` → background disabled. Never start from cache.

### 5.6.4 Install-time check and "no adapter"

No adapter or failed `health()` → `background.enabled=false`; failed disable test → same, `adapter_does_not_detect_disable`. Chat still works. The leader rechecks every 5 min; three failures defer.

### 5.6.5 Service and team agents: ownership

`owner_state`: `owned` → `orphaned` (owner lost; starts return `principal_revoked`, `owner_revoked`) → `pending_owner_acceptance` → `owned`; `retired` terminal. Not `owned` → suspended; grants never transfer. Team agents have an `accountable_admin_principal` with no implicit rights.

## 5.7 Revocation

Confirmed disable or platform block revokes the principal; narrower removals block only the affected scope.

### 5.7.1 Principal revocation sequence

Serialized via the [§13](13-operations-and-recovery.md) deny journal, in one epoch-guarded transaction: set `revoked`, bump `version`; revoke all grants; revoke connections and refresh tokens; cancel background runs and owned service agents; cancel checkpoints and jobs; remove revoked approvers, never substitute an admin; end web sessions and PATs; write `principal.revoked` to audit and outbox. Claimed sends reconcile per [§4.14](04-planes-and-contracts.md#414-reconciliation-on-unknown-outcome); every projection rechecks viewer rights.

### 5.7.2 Time bounds

Browser: §5.5.1 freshness. Background: one turn token lifetime after detection. Grant or link revocation: immediate.

### 5.7.3 Not revocable

Delivered messages, performed mutations, downloads, read memory.

## 5.8 Offline grants and schedules

![Schedules and offline grants](mockups/12-schedules.png)

- API: `/api/v1/agents/{id}/schedules`, `/api/v1/schedules/{id}:run|:disable|:enable`, `/api/v1/grants`.
- `target.kind` is exactly `job` (one job) or `card` (one private Planner card, no execution); else reject.
- Occurrence key `(schedule_id, intended_at_utc)`; intent, audit and queue insert commit together ([§4.11.4](04-planes-and-contracts.md#4114-oban-under-leadership)).
- States: `scheduled`, `checking`, `deferred`, `running`, `succeeded`, `failed`, `skipped`, `cancelled`.

## 5.9 Approvals

Approval lets one tool operation run ([ADR-0034](../adr/0034-approval-card-and-scopes.md)); it never accepts a task result.

### 5.9.1 When an approval is required

Defaults: reads allow; personal writes allow; team writes, tainted writes and first write-capable delegation per session `confirm`; `deny` blocks. Tainted writes and spent `once` need a fresh `once`, never `session` or managed substitution.

### 5.9.2 The approval card

One `approvals` row is the card and decision record for web and Mattermost; channels hold no state. It shows `approval_id`, `request_version`, initiator, target, masked arguments, diff, `params_hash`, deadline (`approvals.deadlineMinutes` 30, ≤ 24 h), audience, rule and state. Scopes: `once` or a bounded `session`; `always` is a separate managed grant request (5.10).

### 5.9.3 Scopes

`once` (default): one successful authorize. `session`: frozen pattern until its shown end. `always`: opens a 5.10 request.

### 5.9.4 Binding the answer

`POST /api/v1/approvals/{id}:answer` (`decision`, `scope`, `request_version`, `params_hash`, `Idempotency-Key`) commits only if: verified identity; in frozen audience, never substituted; fresh `IdpStatus` (else `idp_unavailable`); version and hash match (else `approval_stale` first); card `pending` before deadline; CAS wins (else `approval_already_answered`). Answer, audit and gateway `Oban.insert` commit together.

### 5.9.5 Channels and high-risk cards

`approval.channel = web` makes a card `web_only`; Mattermost shows it read-only.

### 5.9.6 Timeout and cancellation

Timeout is deny (`denied: timeout`). Cancel or new `request_version` → `cancelled`/`superseded`.

### 5.9.7 Approval state machine

`pending` → `approved`, `denied`, `expired`, `superseded`, `cancelled`; `approved` → `consumed` only by gateway authorize. `consumed` never reopens; a retry needs a new card (`request_version + 1`).

![Approval card](mockups/05-approval.png)

## 5.10 Managed grants (`always`)

`requested → active|rejected` by a steward or team admin, never the requester; `active → expired|revoked|invalidated` on schema change. Uses are audited with `grant_id`.

## 5.11 Secrets and the vault

### 5.11.1 What is a secret and where it lives

Refresh tokens, signing keys (30-day rotation) and Mattermost secrets live in the vault; provider keys only in the model gateway; DB and object store credentials only in the hub. None reach pods, logs or plaintext backups.

### 5.11.2 Envelope encryption

Per-row AES-256-GCM data key wrapped by a KEK (`kms` or `secret`); `VaultRewrap` rotates ([ADR-0029](../adr/0029-backup-and-restore-topology.md)).

### 5.11.3 Materialisation

`credentials:materialize` returns one call's token under current authorization; `invalid_grant` → `reauthorization_required`.

### 5.11.4 Logs and audit masking

A redactor strips secrets and token patterns. Audit keeps `params_hash` and masked arguments; raw ones live `approvals.argumentsRetentionDays` (30).

## 5.12 Audit and break-glass

Append-only, hash-chained (`prev_hash`); hub role `INSERT`/`SELECT` only. Audit outage blocks protected admission, not Stop or revocation. Break-glass: reason, ≤ 2 h, another approver, visible to the subject unless `legal_hold`, queries audited, no vault access.

![Audit](mockups/19-audit.png)

## 5.13 Failure modes

IdP down → defer; KMS down → `credential_unavailable`; key leak → `kumoren keys rotate --revoke-old`; failover mid-answer → `stale_epoch`.

## 5.14 Acceptance

Disable revokes everything; blocked IdP defers then skips; no adapter → `background_disabled`; non-revoking IdP fails postflight; concurrent answers yield one decision; changed argument → `approval_stale`; expiry → `denied: timeout`; self `always` refused; no plaintext secrets; audit immutable; only the gateway executes approvals (AT-B14).

## 5.15 Decision records

[ADR-0005](../adr/0005-access-layer-and-policy-engine.md), [ADR-0019](../adr/0019-review-items-and-v1-guards.md), [ADR-0022](../adr/0022-background-start-check-and-revocation.md), [ADR-0023](../adr/0023-synchronous-delegation-v1.md), [ADR-0024](../adr/0024-private-team-agent-state-single-steward.md), [ADR-0026](../adr/0026-hub-leadership-sessions-epoch.md), [ADR-0029](../adr/0029-backup-and-restore-topology.md), [ADR-0034](../adr/0034-approval-card-and-scopes.md), [ADR-0036](../adr/0036-web-ui-vue-nuxt-pinia.md).
