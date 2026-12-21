# 4. Planes and contracts

Module ownership: [ADR-0038](../adr/0038-module-contracts.md). Leadership and epochs: [ADR-0026](../adr/0026-hub-leadership-sessions-epoch.md).

## 4.1 Building blocks and provenance

See [§3.2](03-components.md#32-full-provenance-table).

## 4.2 Planes and trust zones

![Trust zones](diagrams/trust-zones.png)

Z0 clients; Z1 hub (decisions, durable state, vault, signing keys); Z2 gateways (enforce, never decide); Z3 `agent` (pod credential, turn token); Z4 `terminal` (personal pods, no credentials, trusted for nothing); Z5 compute (live-checked job bindings); Z6 upstreams; Z7 company infrastructure.

- Z3–Z5 accept no inbound connections. Only the Z1 driver creates or deletes sandboxes; no remote exec, runtime socket, host credentials or mounts.
- Only Z1 touches the hub database and object storage; Hindsight's database is never in a hub transaction.
- Only tokens enter Z3; tool credentials stay in the vault, provider keys in the model gateway. Z4 is untrusted against Z3 ([§6.3](06-hermes-lifecycle.md#63-agent-and-terminal-boundary-closes-b05)).
- Z3–Z6 content is data, never instruction; reading it taints the turn.
- Results flow Z5 → Z1 → Z3 and Z3 → Z1 → Z0 only.
- Grants and IdP checks happen only in Z1 ([§5.6](05-identity-and-security.md#56-idpstatus-adapter-and-the-background-start-check)).

## 4.3 Contract inventory

Runtime API (4.5–4.7), Gateway API (4.8), Memory API ([§8](08-memory-and-knowledge.md)), model and MCP gateways ([§10](10-models-and-compute.md), [§9](09-registry-skills-mcp.md)), job spec `kumoren.dev/job/v1`, channel adapter ([§7](07-team-agents-and-tasks.md)), admin API `/api/v1` (OpenAPI), hub hints (4.11).

## 4.4 Conventions shared by every hub contract

- IDs: opaque prefixed UUIDv7 (`agt_`, `trn_`, `chk_`, `apr_`, `job_`, `opk_`, `pod_`, `usr_`, `prc_`…). Time: RFC 3339 ms `Z`; durations `_ms`/`_s`.
- JSON; NDJSON event upload; SSE to browsers; body ≤ 1 MiB except streaming uploads.
- Auth: Runtime API bearer; Gateway API mTLS + service token; admin API OIDC cookie or PAT.
- `Kumoren-Protocol: major.minor` on every request. Turn requests carry `Kumoren-Hub-Epoch` and `Kumoren-Session-Epoch`; mismatch → `stale_epoch`.
- Mutations carry `Idempotency-Key`, kept ≥ 24 h with body hash per subject, method, path. Same hash → durable projection after fresh auth and epoch checks; other hash → `idempotency_key_conflict`. A replay never reissues credentials, dispatch or launch.
- Cursor pagination, `limit` ≤ 500; `traceparent`; `trace_id` in every error.

## 4.5 Runtime API v1

Served only to the Engine and restore init, by the current leader. Pod credential: 256-bit, per wake, stored hashed with pod UID; misuse → `pod_credential_invalid`.

### 4.5.1 Endpoints

|Endpoint|Auth|Contract|
|---|---|---|
|`POST /v1/pods:register`|pod|`mode` `wake`/`reconcile` → epochs, `negotiated_features`, signed restore manifest|
|`GET /v1/pods/{id}/control`|pod|long poll ≤ 25 s: `cancel_turn`, `bundle_changed`, `sleep_requested`, `epoch_changed`, `credential_rotated`|
|`POST /v1/turns:next`|pod|`204` or turn, token, `deadline_at`, `model`, `taint`|
|`POST /v1/turns/{id}/events`|turn|NDJSON → `acked_seq`|
|`POST /v1/turns/{id}:heartbeat`|turn (pod for refresh)|new token, `cancel`|
|`POST`/`GET /v1/turns/{id}/checkpoints`|turn, key `checkpoint_id`|`201` binding or `200 inline_result` ([§10.14](10-models-and-compute.md#1014-job--checkpoint-join-b07))|
|`POST /v1/turns/{id}:finish`|turn|status, `home_generation`|
|`/v1/snapshots:*`|turn or pod|[§6.6.3](06-hermes-lifecycle.md#663-commit-protocol)|
|`GET /v1/agents/{id}/bundle`|pod|ETag|
|`POST`/`DELETE /v1/processes`|turn / pod, key `process_id`|registry, `deadline`|
|`POST /v1/pods/{id}:sleep-ready`|pod|`200` or `409 busy`|

### 4.5.2 Rules

- `reconcile` registration allows only checkpoint and snapshot reads and process cleanup; re-registration is never a new turn.
- Processes: bound to turn, pod, epochs; `deadline = started_at + runtime.background_max` (2 h), never reset; one launch; closed IDs → `process_closed`; none while draining.
- One turn per agent. A lost or superseded token is dead.
- Heartbeat every 30 s; refresh only by pod credential naming the last `jti`, with [§5.4.4](05-identity-and-security.md#544-authority-lifetimes) checks; never fork a token lineage.
- At most one effectful call per invocation, bound before its effect.
- A durably accepted checkpoint ends the invocation ([§6.7](06-hermes-lifecycle.md#67-resume-api)). After ACK loss only fenced closure yields `checkpoint_missing`, else `checkpoint_unknown`.
- A continuation never executes an approved call.
- Cancel reaches the pod in 1 s; the Engine finishes `cancelled` with no new action.

## 4.6 Turn lifecycle

|State|Next|
|---|---|
|`queued`|`dispatched`, `deferred`, `cancelled`, `failed`|
|`deferred`|`queued`, `failed`, `cancelled`|
|`dispatched`|`running` (signal in 30 s), `lost`, `cancelled`, `failed`|
|`running`|`paused`, `completed`, `failed`, `cancelled`, `lost`|

- `lost` (terminal): no signal in 30 s, 90 s heartbeat gap, pod gone, old epoch. A committed pause beats loss.
- One recovery turn per checkpoint, only after every operation is final; never replay an effect.
- `deadline_at` persisted at admission: queue 15 min, run 15 min. Quota deferral per [§10.7.2](10-models-and-compute.md#1072-holds).

## 4.7 Event schema

Envelope: `v`, `seq` (gapless from 1), `turn_id`, `agent_id`, `ts`, `type`, epochs, `trace_id`, `data`.

|Type|`data`|
|---|---|
|`token`|`text`, `message_index`|
|`tool_call.started`/`.finished`|`call_id`, `args_digest`, preview ≤ 2 KB, `operation_key`, `error_code`|
|`checkpoint`, `approval.request`, `job.submitted`|mirror durable rows|
|`artifact`, `usage`, `notice`|digest; gateway owns usage|
|`final`, `error`|status, 4.9 code|

- One fenced transaction appends the contiguous suffix; ACK after commit. Gap → `event_out_of_order`.
- Consumers ignore unknown fields; raw arguments stay out unless capture is on.

## 4.8 Gateway API and turn token

Internal mTLS: `jwks`, `revocations`, `mutations:authorize` (30 s single-use `mutation_grant`), `operations/{key}:result`, `credentials:materialize`, `usage:reserve`/`:settle`, `audit:append`.

Turn token: ES256 JWT with `sub`, `act` (`human`, `service_agent`, `team_grant`), `scp`, `mdl`, `tnt`, `hep`, `sep`, `jti`, `exp`. It is a ceiling, not proof; live authority is rechecked at every protected read, mutation and model reservation. Audit persists before authority is released.

## 4.9 Error catalogue

Envelope: `code`, `message`, `retry` (`never`, `same_key`, `after`, `refresh`, `reconcile`), `retry_after_ms`, `trace_id`.

|HTTP|Codes (`retry`)|
|---|---|
|400|`invalid_request`|
|401|`unauthenticated`, `pod_credential_invalid`; `token_expired` (refresh)|
|403|`forbidden`, `principal_revoked`, `approval_required`, `self_approval_forbidden`, `credential_revoked`, `reauthorization_required`, `delegation_denied`, `acl_widening_denied`, `selector_violation`, `model_not_allowed`|
|404|`not_found`, `checkpoint_missing`|
|409|`approval_stale`, `approval_already_answered`, `background_disabled`, `session_superseded`, `turn_cancelled`, `operation_key_conflict`, `idempotency_key_conflict`, `checkpoint_conflict`, `snapshot_incomplete`, `generation_conflict`, `workspace_restored`, `stale_restore`, `process_closed`, `eval_gate_not_passed`, `model_not_selected`, `model_unavailable`; `stale_epoch` (refresh); `event_out_of_order`, `snapshot_digest_mismatch`, `snapshot_not_committed` (same_key); `busy` (after)|
|412|`precondition_failed` (refresh)|
|413|`payload_too_large`, `workspace_limit_exceeded`, `home_too_large`, `work_too_large`|
|422 / 426|`unsupported_capability`, `signature_invalid`; `protocol_unsupported`, `runtime_version_blocked`|
|429|`quota_exhausted`, `verification_reserve`, `model_busy`, `target_busy`; `rate_limited` (after)|
|5xx|`internal` (same_key, 3×); `upstream_error`, `upstream_timeout`; `outcome_unknown` (reconcile)|
|503|`credential_unavailable`, `checkpoint_unknown`, `hub_not_leader`, `idp_unavailable`, `memory_unavailable`, `terminal_unavailable` (after)|

Unmarked codes are `never`. `idp_unavailable` on a delegated hop is `never`. Answer precedence: [§5.9.4](05-identity-and-security.md#594-binding-the-answer). One code set across events and APIs; CI fails on unmapped codes.

## 4.10 Versioning and compatibility

- Wire contracts are additive within a major; hub R supports R and R−1; unknown `crit` extensions rejected. Admin API v2 needs an ADR. DB: expand → migrate → contract.
- `negotiated_features` is the exact intersection, persisted per registration. Unnegotiated events → `invalid_request`, no ACK. No common version → `protocol_unsupported`, pod exits, pin shown out of support ([§6.8](06-hermes-lifecycle.md#68-runtime-rollout)). No silent fallback.
- Upgrade order: DB → hub (standby first) → gateways → pods on next wake.

## 4.11 Hub leadership and sessions

### 4.11.1 Connection classes

One direct leadership session, 1–2 direct listener sessions, a transactional pool (20). A pooler `database.url` requires `database.directUrl`, proven by preflight.

### 4.11.2 Leadership

- `pg_try_advisory_lock` plus `hub_leadership.epoch + 1`; standby retries every 2 s.
- `idle_session_timeout = 8s`, renewal 1 s, dispatch lease < 2 s checked before every claim; detection 11 s.
- On loss the leader fences at once: `hub_not_leader`, Oban and actors paused, not Ready. Listener loss does not fence.

### 4.11.3 Notifications are hints

`NOTIFY` only wakes consumers. Facts are rows with monotonic sequences; consumers rescan after reconnect and every 30 s.

### 4.11.4 Oban under leadership

- H16 owns the queue boundary over H15 (Oban OSS): only the leader dispatches, fetches, schedules and prunes Oban work, and every worker crosses the typed FFI into a versioned Gleam command (IDs, not secrets; unknown version fails).
- H37 Schedules owns triggers and occurrences; H16 only enqueues ([§3.2.1](03-components.md#321-g0-crosswalk-at-b15)).
- Transaction boundary owner: [kumoren-hub](18-repositories.md#1832-kumoren-hub--control-plane). Domain SQL and `Oban.insert` share one `Repo.transaction`; no network I/O inside.

### 4.11.5 Failover sequence

Fence ≤ 2 s; next unrelated dispatch ≤ 30 s ([§14](14-performance-and-quality.md)). The sweep marks old-epoch turns `lost`, expires `authorized` operations, turns `dispatched` into `unknown`. Pods re-register with 0.5–5 s backoff.

### 4.11.6 Session actors and session epoch

One actor per active agent. `session_epoch` increments on takeover, reset, pod replacement, deletion or suspension; older values are fenced.

## 4.12 Epoch-checked mutations

- In the hub every mutation locks `hub_leadership`, then `agents` rows in ID order, and aborts with `stale_epoch` on mismatch; statement limits 2 s, PostgreSQL 16+ watchdog 5 s ([§11](11-company-infrastructure.md)).
- Gateways call `mutations:authorize`: epochs, `jti`, principal version, `Authorizer.check`, approval binding (`operation_key`, `params_hash`, `request_version`, deadline, scope). `once` is consumed in one fenced transaction and never restored.
- CAS `authorized → dispatched`; only the winner sends, once. Only the gateway presents `approval_id`.

## 4.13 Operation keys

- `opk_` assigned before any effect, reused on retry, recovery and failover. `(subject, operation_key)` is unique with `params_hash`; other hash → `operation_key_conflict`.
- Classes: `keyed`, `natural`, `reconcilable`, `none` (default).
- States: `planned`, `awaiting_approval`, `authorized`, `expired`, `dispatched`, `succeeded`, `failed`, `unknown`, `reconciling`, `not_performed`, `needs_human`, `retry_pending`, `abandoned`.

## 4.14 Reconciliation on unknown outcome

- The `dispatched` claim is the acceptance point; `send_deadline` (≤ 30 s) is never extended.
- `keyed`: retry with the same key inside the dedup window. `natural`: retry only if identical. `reconcilable`: probe at 10 s, 60 s, 5 min. `none`: reconciliation card. Otherwise `needs_human`.
- `not_performed` needs proved receiver closure. Probes need current read rights.
- Max three attempts; each retry needs fresh authorization. No continuation while an operation is nonterminal. Every transition is audited.

## 4.15 Retry rules

Register and `turns:next`: 0.5–5 s jitter. Events: resume from `acked_seq`. Heartbeat: 1, 2, 4 s. Snapshots: 3 attempts, then `save_failed`. Model: 2 retries before first byte. Oban: 10 attempts. Delegated calls: never. IdP deferral up to `background.idpDeferMax` (6 h). `never`/`reconcile` stop retries.

## 4.16 Failure modes

DB loss, partition or freeze fence the leader; pod or gateway loss mid-mutation → `unknown` → reconciliation; pod time is never trusted.

## 4.17 Acceptance

Pooler without `directUrl` blocks install; leader kill → `hub_not_leader` in 2 s, standby dispatch in 30 s, no double dispatch; SIGSTOP stale work rejected; 5 min `NOTIFY` loss loses nothing; changed argument → `approval_stale`; lost `once` response → no duplicate effect (AT-B06, AT-B14); probes find lost posts; recovery only after reconciliation; upload replay has no gaps or duplicates; R/R−1 negotiation; every 4.9 code has a negative test; only the MCP gateway executes approved calls; process replay launches once.

## 4.18 Decision records

[ADR-0026](../adr/0026-hub-leadership-sessions-epoch.md), [ADR-0001](../adr/0001-control-plane-and-runtime-boundary.md), [ADR-0013](../adr/0013-control-and-compute-planes.md), [ADR-0019](../adr/0019-review-items-and-v1-guards.md), [ADR-0022](../adr/0022-background-start-check-and-revocation.md), [ADR-0027](../adr/0027-job-checkpoint-join-one-database.md), [ADR-0034](../adr/0034-approval-card-and-scopes.md).
