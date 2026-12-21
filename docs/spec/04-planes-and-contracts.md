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

- IDs: opaque prefixed UUIDv7 (`agt_`, `trn_`, `chk_`, `apr_`, `job_`, `opk_`, `cal_`, `chn_`, `pod_`, `usr_`, `prc_`); order by ID only within one type. Time: RFC 3339 ms `Z`; durations `_ms`/`_s`.
- `application/json`; `application/x-ndjson` event upload; `text/event-stream` to browsers; UTF-8 only; body ≤ 1 MiB except streaming snapshot/artifact uploads; only the hub talks to S3.
- Auth: Runtime API bearer; Gateway API mTLS + service token; admin API OIDC cookie or PAT.
- `Kumoren-Protocol: major.minor` (`Kumoren-Protocol: <major>.<minor>`) on every request, echoed negotiated in every response; major also in the path. Turn requests carry `Kumoren-Hub-Epoch` and `Kumoren-Session-Epoch`; mismatch → `stale_epoch`.
- Mutations carry `Idempotency-Key`, kept ≥ 24 h with body hash per subject, method, path. Same hash → durable projection after fresh auth and epoch checks; other hash → `idempotency_key_conflict`. A replay never reissues credentials, dispatch or launch.
- Pagination `?after=<cursor>&limit=<n>`, `limit` ≤ 500, response `next_cursor` or `null`; `traceparent`; `trace_id` in every error.

## 4.5 Runtime API v1

Served only to the Engine and restore init, by the current leader. Pod credential: 256-bit, per wake, stored hashed with pod UID, readable only in `agent` ([§6.2](06-hermes-lifecycle.md#62-pod-composition)); misuse → `pod_credential_invalid`.

### 4.5.1 Endpoints

|Endpoint|Auth|Request → response|
|---|---|---|
|`POST /v1/pods:register`|pod|`runtime_version`, `engine_version`, `protocol_versions`, `features`, `pod_uid`, `restored_generation`, `view_digest`, `mode` (`wake`/`reconcile`) → `agent_id`, `wake_id`, `protocol`, `negotiated_features`, `hub_epoch`, `session_epoch`, signed filtered restore manifest (no handles), `bundle_digest`, `limits`, `workspace_epoch`|
|`GET /v1/pods/{pod_id}/control?after={seq}`|pod|long poll ≤ 25 s → `cancel_turn`, `bundle_changed`, `sleep_requested`, `epoch_changed`, `credential_rotated`, each with `seq`|
|`POST /v1/turns:next`|pod|`wait_s` ≤ 25, `last_turn_id` → `204`, or turn: `turn_id`, `kind` (`input`/`continuation`; recovery names `recovery_of`), `checkpoint_id`, `tool_call_id`, `expected_generation`, `pre_result_ref`, `continuation_marker`, `payload`, `profile_version`, `bundle_digest`, `tool_profile_id`, `memory_banks`, `model`, `turn_token`, `token_expires_at`, `deadline_at`, `hub_epoch`, `session_epoch`, `taint`|
|`POST /v1/turns/{turn_id}/events`|turn|NDJSON (4.7) → `{"acked_seq": n}`|
|`GET /v1/turns/{turn_id}/events:ack`|turn|→ `{"acked_seq": n}`|
|`POST /v1/turns/{turn_id}:heartbeat`|turn (pod for expiry/lost refresh)|`step_seq`, `refresh_of` (last `jti`), `state` → `turn_token`, `token_expires_at`, `cancel`, `deadline_at`|
|`POST /v1/turns/{turn_id}/checkpoints`|turn, `Idempotency-Key: <checkpoint_id>`|`checkpoint_id`, `kind` (`pending_approval`/`pending_job`/`pending_call`), `step_seq`, `tool_call_id`, `operation_key`, `params_hash`, `pre_result_ref`, `continuation_marker`, kind body → `201` (`approval_id`/`job_id`/`call_id`, `state`) or, for a selected inline job, `200 inline_result` with `job_id`, `outcome_ref` ([§10.14](10-models-and-compute.md#1014-job--checkpoint-join-b07))|
|`GET /v1/turns/{turn_id}/checkpoints/{checkpoint_id}`|pod + epoch headers|`200` binding or inline selection; `404 checkpoint_missing` only for fenced absence, else `503 checkpoint_unknown`|
|`POST /v1/turns/{turn_id}:finish`|turn, key `turn_id`|`status`, `final_text_digest`, `home_generation`, `usage_summary`, `error` → `200`|
|`POST /v1/snapshots:begin` (`/v1/snapshots:*`)|turn or pod|`kind`, `size_bytes`, `sha256`, `base_generation`, `snapshot_request_id`, `workspace_epoch`, `reason` → `generation`, `kind`, `expires_at` only ([§6.6.3](06-hermes-lifecycle.md#663-commit-protocol))|
|`PUT /v1/snapshots/{generation}/{kind}`|turn or pod + epochs|`Idempotency-Key: <snapshot_request_id>`, archive stream → `204`; no bearer URL|
|`GET /v1/snapshots/by-id/{snapshot_request_id}`|turn or pod, same agent and scope|reservation or committed outcome, no upload right|
|`POST /v1/snapshots/{generation}:commit`|turn or pod|`snapshot_request_id`, `home_digest` and/or `work_digest`, `manifest` → `200` manifest pointer|
|`GET /v1/agents/{agent_id}/bundle`|pod, `If-None-Match`|`200` digests or `304`|
|`POST /v1/processes`|turn, `Idempotency-Key: <process_id>`|`process_id`, `owner_context`, `pod_uid`, `epoch` → `201` with `started_at`, `deadline`|
|`DELETE /v1/processes/{process_id}`|pod, same key|→ `204` incl. repeat|
|`POST /v1/pods/{pod_id}:sleep-ready`|pod|`work_generation`, `background_processes` → `200` or `409 busy`|
|`GET /v1/wakes/{wake_id}/view/{part}`|init-only handle|filtered `manifest`/`home`/`work`/profile part ([§8.4.5](08-memory-and-knowledge.md#845-restore)); `stale_restore`, `forbidden`|

Short forms (`{id}` = the typed ID above): `GET /v1/pods/{id}/control`, `POST /v1/turns/{id}/events`, `GET /v1/turns/{id}/events:ack`, `POST /v1/turns/{id}:heartbeat`, `GET /v1/turns/{id}/checkpoints`, `POST /v1/turns/{id}:finish`, `GET /v1/agents/{id}/bundle`, `POST /v1/pods/{id}:sleep-ready`.

### 4.5.2 Rules

- `reconcile` registration allows only checkpoint and snapshot reads and process cleanup; re-registration is never a new turn.
- Processes: bound to turn, pod, epochs; `deadline = started_at + runtime.background_max` (2 h), never reset; one launch; closed IDs → `409 process_closed`; none while draining.
- One turn per agent: `turns:next` returns `204` while one is `dispatched` or `running`. A lost or superseded token is dead.
- Heartbeat every 30 s; refresh only by pod credential naming the last `jti`, with [§5.4.4](05-identity-and-security.md#544-authority-lifetimes) checks; never fork a token lineage.
- At most one effectful call per invocation, bound before its effect.
- A durably accepted checkpoint ends the invocation; `finish: paused` is bookkeeping, not a commit point ([§6.7](06-hermes-lifecycle.md#67-resume-api)). After ACK loss only fenced closure yields `checkpoint_missing`, else `checkpoint_unknown`. Inline selection read-back returns `state: inline_result`, `job_id`, binding digest only.
- A continuation never executes an approved call.
- Cancel reaches the pod in 1 s; the Engine finishes `status: cancelled` at the next step boundary with no new action.

## 4.6 Turn lifecycle

|State|Next|
|---|---|
|`queued`|`dispatched`, `deferred`, `cancelled`, `failed`|
|`deferred`|`queued`, `failed`, `cancelled`|
|`dispatched`|`running` (signal in 30 s), `lost`, `cancelled`, `failed`|
|`running`|`paused`, `completed`, `failed`, `cancelled`, `lost`|

- `lost` (terminal): no signal in 30 s, 90 s heartbeat gap, pod gone, old epoch. A committed pause beats loss.
- One recovery turn per checkpoint, only after every operation is final; never replay an effect.
- `deadline_at` and a durable expiry timer persisted at admission: queue 15 min, run 15 min; timer and workers CAS at dequeue and dispatch. Quota deferral per [§10.7.2](10-models-and-compute.md#1072-holds).
- Approval, job and call waits run outside the turn timer; a continuation gets a new window, never extending a call, chain, grant or job deadline. Only inline job wait suspends the active clock. An ambiguous live effect can outlast the turn, never extend it.

## 4.7 Event schema

Envelope: `v`, `seq` (gapless from 1), `turn_id`, `agent_id`, `ts`, `type`, `hub_epoch`, `session_epoch` (stale dropped), `trace_id`, `span_id`, `data`.

|Type|`data`|
|---|---|
|`token`|`text`, `channel` (`content` only; no private reasoning), `message_index`|
|`terminal.exec`|`command_class`, `exit_status`, `duration_ms`, `timed_out`; no command text unless content capture is on|
|`tool_call.started`|`call_id`, `server`, `tool`, `args_digest`, `args_preview` (redacted ≤ 2 KB), `mutating`, `operation_key`|
|`tool_call.finished`|`call_id`, `status` (`ok`, `error`, `denied`, `approval_required`, `unknown_outcome`), `result_digest`, `truncated`, `artifact_ref`, `duration_ms`, `error_code`|
|`checkpoint`, `approval.request`, `job.submitted`|mirror durable rows|
|`call.started`|`call_id`, `chain_id`, `parent_call_id`, `target_agent_id`, `depth`|
|`artifact`|`artifact_digest`, `name`, `media_type`, `size_bytes`, `saved`|
|`usage` (UI only; gateway row is authoritative)|`request_id`, `endpoint_id`, `model_requested`, `model_actual`, `route`, `input_tokens`, `output_tokens`, `cache_read_tokens`, `reserved_cost`, `settled_cost`|
|`notice`|`code` (`model_busy`, `token_refresh`, `unsaved_files`), `retry_after_s`, `text`|
|`final`|`status`, `text_digest`, `message_count`|
|`error`|`code` (4.9), `message`, `retryable`|

- Batches: complete LF-terminated NDJSON lines, ≤ 1 MiB per event and batch; oversize or malformed batches rejected atomically; changed `(turn_id, seq)` → `idempotency_key_conflict`.
- One fenced transaction appends the contiguous suffix; ACK after commit. Gap → `event_out_of_order` (resend from `expected_seq`); `events:ack` reads the durable cursor (initially 0), resend from `acked_seq + 1`.
- Consumers ignore unknown fields; raw arguments stay out unless capture is on.

## 4.8 Gateway API and turn token

Internal mTLS + gateway service token:

|Endpoint|Request → response|
|---|---|
|`GET /internal/v1/jwks`|turn and job token keys with `kid`|
|`GET /internal/v1/revocations?after={seq}`|long poll → revoked `jti`, principals, `principal_version` bumps|
|`POST /internal/v1/mutations:authorize`|token, `operation_key`, `params_hash`, `action`, `resource`, `attempt_id`, `request_version`, `approval_id` → `decision` (`allow`/`deny`/`approval_required`), `mutation_grant` (signed, 30 s, single-use, bound to attempt, key, hash, version, epochs), `idempotency_class`|
|`POST /internal/v1/operations/{operation_key}:result` (`operations/{key}:result`)|`attempt_id`, `outcome` (`succeeded`/`failed`/`unknown`), `receiver_ref`, `error_code`|
|`POST /internal/v1/credentials:materialize`|`mutation_grant` (writes), turn or scoped job token (reads) or single-use `probe_id` ≤ 30 s (reconciliation only), narrowed selector, `connection_id` → `send_deadline` (writes), one-call access token|
|`POST /internal/v1/usage:reserve`|token, `request_id`, input bound, output cap, model, price version → `reservation_id`, `max_tokens`|
|`POST /internal/v1/usage:settle`|`request_id`, `reservation_id`, evidence, usage, `model_actual`, `route`, `status`; one charge per `request_id`|
|`POST /internal/v1/audit:append`|audit batch; idempotent by `event_id`|

Turn token: ES256 JWT, `typ: kumoren-turn+jwt`, claims `iss`, `aud`, `sub`, `act` (`human`, `service_agent`, `team_grant`; unknown kinds rejected), `kch` (`chain_id`, `call_id`, `depth`, payer), `tid` (teams), `scp`, `mdl`, `mem`, `tnt`, `hep`, `sep`, `pv` (principal version), `jti`, `iat`, `exp`. It is a ceiling, not proof; live authority is rechecked at every protected read, mutation and model reservation. Refresh JWKS once on unknown `kid` (rate-limited); deny unresolved keys. Audit persists before authority is released; a full or unavailable audit buffer blocks new protected work, not cancellation.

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

Unmarked codes are `never`. `idp_unavailable` on a delegated hop is `never`. Answer precedence: [§5.9.4](05-identity-and-security.md#594-binding-the-answer). One code set across `tool_call.finished.error_code`, `error` events and APIs; CI fails on unmapped codes.

## 4.10 Versioning and compatibility

- Runtime API: path `/v1`, `Kumoren-Protocol: 1.minor`; Gateway `/internal/v1`; job spec `apiVersion: kumoren.dev/job/v1`. Wire contracts are additive within a major; hub R supports R and R−1; unknown `crit` extensions rejected. Admin API v2 needs an ADR. DB: expand → migrate → contract.
- `negotiated_features` is the exact intersection, persisted per registration. Unnegotiated events → `invalid_request`, no ACK. No common version → `protocol_unsupported`, pod exits, pin shown out of support ([§6.8](06-hermes-lifecycle.md#68-runtime-rollout)). No silent fallback.
- Admin API: `Deprecation` and `Sunset` headers; v2 coexists ≥ 2 releases. Job spec v1: unknown fields rejected at submit, valid for all 1.x. R−1 readiness accepts R's expanded schema. Snapshot `manifest_version`: unknown required fields rejected; R and R−1 restore either.
- Upgrade order: DB → hub (standby first) → gateways → pods on next wake. Until every verifier supports a new claim extension, issue only the common claim profile.

## 4.11 Hub leadership and sessions

### 4.11.1 Connection classes

One direct leadership session, 1–2 direct listener sessions (`Postgrex.Notifications`), a transactional pool (20). A pooler `database.url` requires `database.directUrl`; preflight proves it holds an advisory lock across two transactions and receives `NOTIFY`. Pooled connections use unnamed prepared statements.

### 4.11.2 Leadership

- Row `hub_leadership(id = 1, epoch bigint, holder text, acquired_at timestamptz)`; `pg_try_advisory_lock(<installation lock key>)` (`pg_try_advisory_lock`), then on the same session `hub_leadership.epoch + 1` returns the hub epoch (own 6 s budget; on timeout or uncertain commit stay fenced and reacquire); standby retries every 2 s. A fresh leadership check after epoch commit precedes dispatch.
- Leadership backend: set and verify `idle_session_timeout = '8s'`, `idle_in_transaction_session_timeout = '2s'` (`idle_session_timeout = 8s`, `idle_in_transaction_session_timeout = 2s`; else do not lead); autocommit, no pipelining or auto-reconnect; renewal 1 s; dispatch lease < 2 s checked before every claim, never auto-renewed after expiry; detection 11 s.
- On loss the leader fences at once: `hub_not_leader`, Oban and actors paused, not Ready. Listener loss does not fence.

### 4.11.3 Notifications are hints

`NOTIFY` only wakes consumers. Facts are rows with monotonic sequences; consumers rescan after reconnect and every 30 s. Commit `LISTEN` before the journal snapshot; assign per-stream sequences under a row lock through commit; read `as_of_seq` and projection from one DB snapshot, never max(outbox ID).

### 4.11.4 Oban under leadership

- H16 owns the queue boundary over H15 (Oban OSS): only the leader dispatches, fetches, schedules and prunes Oban work, and every worker crosses the typed FFI into a versioned Gleam command (IDs, not secrets; unknown version fails).
- H37 Schedules owns triggers and occurrences; H16 only enqueues ([§3.2.1](03-components.md#321-g0-crosswalk-at-b15)).
- Transaction boundary owner: [kumoren-hub](18-repositories.md#1832-kumoren-hub--control-plane). Domain SQL and `Oban.insert` share one `Repo.transaction` on the same Repo, connection and BEAM process; any error (including insert) rolls back; success only after commit; no network I/O inside.

### 4.11.5 Failover sequence

Fence ≤ 2 s; next unrelated dispatch ≤ 30 s ([§14](14-performance-and-quality.md)). The sweep marks old-epoch turns `lost`, expires `authorized` operations, turns `dispatched` into `unknown`. Pods re-register with 0.5–5 s backoff.

### 4.11.6 Session actors and session epoch

One actor per active agent. `session_epoch` (`agents.session_epoch`) increments on takeover, reset, pod replacement, deletion or suspension; older values are fenced.

## 4.12 Epoch-checked mutations

- In the hub every mutation locks `hub_leadership`, then `agents` rows in ID order, and aborts with `stale_epoch` on mismatch; before the first lock set and verify `SET LOCAL statement_timeout = '2s'` and `SET LOCAL idle_in_transaction_session_timeout = '2s'` (`statement_timeout`, `idle_in_transaction_session_timeout`), pooled or direct. The PostgreSQL 16+ watchdog ([§11](11-company-infrastructure.md)) terminates the backend 4 s after transaction start, lock released within 5 s total; if unverifiable, block fenced writes and takeover.
- Gateways call `mutations:authorize`: epochs, `jti`, principal version, `Authorizer.check(principal, action, resource, context)` (`Authorizer.check`) on current data, approval binding (`operation_key`, `params_hash`, `request_version`, deadline, scope). `once` is consumed in one fenced transaction and never restored.
- CAS `authorized → dispatched`; only the winner sends, once. Only the gateway presents `approval_id`.

## 4.13 Operation keys

- `opk_<uuidv7>` assigned before any effect, reused on retry, recovery and failover. `(subject, operation_key)` is unique with `params_hash`; other hash → `operation_key_conflict`.
- Synchronous delegation: persist `(chain_id, call_id, target_agent_id)` before first enqueue, bound to edge, root payer, request digest, operation key; reuse across retries and recovery; reject target or binding changes for the same `(chain_id, call_id)`; a duplicate returns current state, never another child, reservation or deadline.
- Classes: `keyed`, `natural`, `reconcilable`, `none` (default).
- Receiver `authority_fence` (`effect_commit` or `none`; missing or unverified → `none`) comes from the pinned registry, never the caller. Strict policy requires `effect_commit` at authorization and claim and a passed delayed-commit test (4.17).
- States: `planned`, `awaiting_approval`, `authorized`, `expired`, `dispatched`, `succeeded`, `failed`, `unknown`, `reconciling`, `not_performed`, `needs_human`, `retry_pending`, `abandoned`.

## 4.14 Reconciliation on unknown outcome

- The `dispatched` claim is the acceptance point; `send_deadline` (≤ 30 s) is never extended.
- `keyed`: retry with the same key inside the dedup window. `natural`: retry only if identical. `reconcilable`: probe at 10 s, 60 s, 5 min. `none`: reconciliation card. Otherwise `needs_human`.
- `not_performed` needs receiver closure or a verified latest-commit bound; five minutes is not a no-send proof; else `needs_human`. Probes need current read rights.
- Messenger posts are `reconcilable`: the operation key goes into post `props`.
- Max three authorized attempts including the first, 1 s then 2 s backoff; each retry needs fresh authorization. No continuation while an operation is nonterminal. Every transition is audited.

## 4.15 Retry rules

Register, `turns:next`, checkpoints, processes, finish, sleep-ready: 0.5 s doubling to 5 s, jitter. Events: 0.2 s doubling to 5 s, resume from `acked_seq`. Heartbeat: 1, 2, 4 s. `snapshots:begin`, upload, commit: 1 s doubling to 10 s, 3 attempts, then `save_failed`. Model before first byte: 1 s, 2 s (2 retries); after streaming began: none; 429: wait ≤ 60 s only for proven unbilled responses, then `model_busy`. MCP read tool: 0.5 s, 1 s (2 retries). Oban: 10 attempts, backoff capped at 10 min. Delegated calls: never. IdP deferral up to `background.idpDeferMax` (6 h). `never`/`reconcile` stop retries.

## 4.16 Failure modes

DB loss, partition or freeze fence the leader; pod or gateway loss mid-mutation → `unknown` → reconciliation; pod time is never trusted.

## 4.17 Acceptance

1. Pooler `database.url` without `directUrl`: install refused, setting named.
2. `pg_terminate_backend` on the leadership connection: `hub_not_leader` in 2 s; standby dispatches in 30 s; no turn dispatched by two replicas (audit per epoch).
3. SIGSTOP leader 30 s, TCP alive: lock release, standby epoch commit and dispatch eligibility before thaw; on thaw stale work and buffered success rejected. Idle timeout disabled: readiness fails.
4. All `NOTIFY` dropped 5 min: no mailbox entry, answer or job event lost.
5. Pre-failover token: `mutations:authorize` → `stale_epoch`; reads stay under online checks ([§9.9](09-registry-skills-mcp.md#99-mcp-call-authorization-through-agentgateway)).
6. Changed argument after approval: `approval_stale`, no upstream call.
7. Keyed effect, lost response, `once`: one send until fresh approval, then two sends, one effect. Failover before claim: zero, then one; after claim: unknown. Same with `natural`, live/revoked grants, stale cards (AT-B06, AT-B14).
8. Lost `reconcilable` Mattermost post: never re-sent; probe marks `succeeded`; exactly one post.
9. Lost `none` call: reconciliation card; nothing repeated before a human answer.
10. Recovery turn only after reconciliation; `unknown`/`needs_human` keeps the conversation interrupted.
11. Interrupted upload resumes with no duplicate or missing events.
12. Runtime outside the protocol window: `protocol_unsupported`; pin shown out of support.
13. Every 4.9 code has an automated negative test.
14. ADR-0018 slice and queue checks: zero lost, zero duplicated external actions (failover, DB break during submit, resubscription).
15. Yield = durable checkpoint and ended invocation; mixed or parallel batch rejected; re-proposal under a new model call id does not execute.
16. Runtime cannot present an approval or execute an approved call; the MCP gateway executes once per authorized attempt.
17. Every model request carries `mdl` and reaches only the gateway; fallback or auxiliary route rejected; mismatched route fails the turn.
18. Dispatcher frozen before/after claim, revoke, fail over, thaw: zero pre-claim sends, ≤ 1 accepted send, no second permit, zero stale effects at a strict receiver; lost claim ACK gives no resend; strict mode refused against an unfenced receiver.
19. PG16: freeze a pooled client after `FOR SHARE`; separately run short statements past 4 s: backend terminated, lock released within 5 s, no stale commit, dispatch within 30 s; direct and after failover; watchdog disabled → writes stop.
20. Processes: duplicate POST, lost DELETE/ACK, Hub restart: one launch, unchanged deadline, `busy` on count/registry disagreement, repeat DELETE `204`, no resurrection; foreign pod, stale epoch, altered binding rejected; deadline enforced while disconnected.
21. R/R−1 with partial and empty optional overlap; unnegotiated event rejected without ACK; R−1 gateway blocks critical activation; upgrade and rollback.
22. Lost `201`, token expiry, takeover: one continuation, zero repeated effects; only proved absence yields `checkpoint_missing`.
23. Hub killed after ACK of token 1000 before `final`: prefix once across takeover, resync, duplicate upload; changed duplicate and oversized line rejected; racing publishers: no gap or duplicate.
24. Expiry mid-tool: only the current assignment refreshes; foreign pod, stale epochs, revoked principal rejected; replayed snapshot reservation after revocation: no upload right; unknown signing key, blocked audit: zero new sends.
25. Expiry/dequeue/timer races across failover, quota exhaustion, call deadline, reconciliation > 15 min: no late start or revival; expired matching answer → `approval_already_answered`, changed hash → `approval_stale`.
26. Synchronous edge replayed across takeover: one child, one sublimit; changed target or digest: conflict, no execution or charge.
27. Accepted request delayed beyond the 5 min probe: no retry until verified closure. Personal and multi-caller isolation on Kubernetes and rootless Podman ([§6.10](06-hermes-lifecycle.md#610-acceptance)).

## 4.18 Decision records

[ADR-0026](../adr/0026-hub-leadership-sessions-epoch.md), [ADR-0001](../adr/0001-control-plane-and-runtime-boundary.md), [ADR-0013](../adr/0013-control-and-compute-planes.md), [ADR-0019](../adr/0019-review-items-and-v1-guards.md), [ADR-0022](../adr/0022-background-start-check-and-revocation.md), [ADR-0027](../adr/0027-job-checkpoint-join-one-database.md), [ADR-0034](../adr/0034-approval-card-and-scopes.md).
