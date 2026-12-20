# 4. Planes and contracts

[ADR-0038](../adr/0038-module-contracts.md) defines module ownership, vertical slices and adapter boundaries.

**Purpose.** This chapter fixes the trust zones of a Kumoren installation and every contract that
crosses a zone boundary: the Runtime API between the hub and an agent pod, the event schema of a
turn, the shared error catalogue, versioning and compatibility rules, and retry rules. It also
specifies how the hub stays correct when its leader changes: leadership and `LISTEN` on dedicated
non-pooled connections, epoch-checked mutations, operation keys and reconciliation of external
actions whose outcome is unknown. Together these sections close review blocker B06.

Persist the absolute turn deadline at admission. Arm an independent durable expiry timer in
the admission transaction; check again at dequeue. Either path may expire a queued turn by
state CAS; a late worker cannot dispatch. Test blocked queue, timer redelivery and failover.

## 4.1 Building blocks and provenance

Every building block used in this chapter, with its provenance mode (see
[03-components.md](03-components.md) for the full map and licences):

| Block | Provenance |
|---|---|
| PostgreSQL (advisory locks, `LISTEN/NOTIFY`, row locks) | PostgreSQL — adopt — https://www.postgresql.org/docs/ |
| Postgrex (driver, `Postgrex.Notifications`) | Postgrex — adopt — https://hexdocs.pm/postgrex/ |
| Ecto SQL (transactional bridge) | Ecto SQL — adopt — [Ecto SQL](https://hexdocs.pm/ecto_sql/); https://hexdocs.pm/ecto/ |
| Oban OSS (durable jobs, schedules) | Oban — adopt — https://hexdocs.pm/oban/ |
| Gleam on BEAM/OTP, supervised processes | https://hexdocs.pm/gleam_otp/ — adopt |
| HTTP and browser SSE | Wisp and Mist — adopt — https://hexdocs.pm/wisp/ and https://hexdocs.pm/mist/ |
| Kumoren Engine (the only agent loop) | own; [Hermes Agent](https://github.com/NousResearch/hermes-agent) is a historical functional reference only |
| Engine transport, terminal client and snapshot client | own, built into the runtime release |
| Runtime API, event schema, checkpoint model, epoch, operation keys, reconciliation | own, no reference |
| Approval event in the turn stream, `deny < confirm < allow` | Telegram Dictator — idea — https://github.com/TelegramMessenger/Dictator/blob/main/docs/architecture.md |
| Idempotency keys on mutating HTTP requests | IETF Idempotency-Key header draft — idea — https://datatracker.ietf.org/doc/draft-ietf-httpapi-idempotency-key-header/ |
| JSON Web Tokens (turn token) | JWT, RFC 7519 — adopt — https://www.rfc-editor.org/rfc/rfc7519 |
| Model gateway | LiteLLM (MIT core) — adopt — https://github.com/BerriAI/litellm |
| MCP gateway | agentgateway — adopt — https://github.com/agentgateway/agentgateway |
| Messenger adapter target | Mattermost REST API — adopt — https://developers.mattermost.com/api-documentation/ |
| Agent pods, Jobs | Kubernetes — adopt — https://kubernetes.io/docs/ |

Rejected platforms and why they are not used are recorded once in
[references.md](../references.md); this chapter does not repeat them.

## 4.2 Planes and trust zones

![Trust zones](diagrams/trust-zones.png)

The diagram shows the three planes, the trust boundaries between them, the path by which a result
returns to the user, where grants are issued, and where the hub asks the IdP about a principal.
Kumoren has three planes ([../architecture.md#1-system-elements](../architecture.md#1-system-elements)):
the **control plane** (the hub and its gateways), the **agent runtime** (one agent pod per agent)
and the **compute plane** (jobs). Planes are not trust zones: a plane may contain several zones,
and the table below is binding.

| Zone | Contents | Trusted for | Not trusted for | Holds credentials |
|---|---|---|---|---|
| Z0 Clients | browsers, Mattermost, external MCP clients | nothing; every request is authenticated | — | user's own session cookie or token |
| Z1 Hub | hub replicas (leader and standby), Oban workers, executors, `Authorizer`, vault | all decisions, all durable state | — | DB credentials, vault master key, signing keys, IdP client secret |
| Z2 Gateways | model gateway, MCP gateway, egress proxy | enforcing decisions carried in tokens and online checks | making policy decisions of their own | provider keys (model gateway), per-call tool access tokens (MCP gateway, never refresh tokens) |
| Z3 Agent container | Kumoren Engine in the `agent` container | running the reasoning loop of one agent | any decision; any content it produced | pod credential (per wake), turn token (1–5 min) |
| Z4 Terminal container | the `terminal` container of the same pod | nothing | everything | none |
| Z5 Compute | job pods / local containers | nothing | everything | job-scoped grants that expire at the deadline |
| Z6 Upstreams | model endpoints, MCP servers, tool APIs, the messenger | their own answers, never their content as instructions | — | their own |
| Z7 Company infrastructure | IdP, PostgreSQL, object store, KMS, DNS, CA | identity, storage, keys | — | — |

Rules for crossing boundaries:

1. **Direction.** Z3, Z4 and Z5 never accept inbound connections from outside the pod or job;
   they dial out to the hub (Z1) and to gateways (Z2). The hub reaches Z3 only through Kubernetes
   (create, delete, exec is not used) and through responses to calls the pod made.
2. **No database below Z1.** Only Z1 connects to the hub database and its schemas. Hindsight owns a
   separate PostgreSQL/pgvector database in Z1; the hub never writes it and it is not part of a hub
   transaction. Gateways (Z2) report usage and audit to the hub API and never write hub tables.
3. **Tokens, not secrets, cross into Z3.** The `agent` container receives the pod credential and turn
   tokens. Tool credentials stay in the vault (Z1) and are materialised per call in the MCP gateway
   (Z2). Provider keys stay in the model gateway.
4. **Z4 is untrusted against Z3.** The `terminal` container shares only the data volume. It cannot
   reach the runtime control socket or the pod credential; the file-level boundary is specified in
   [06-hermes-lifecycle.md](06-hermes-lifecycle.md) (closes B05) and is a precondition for this
   chapter.
5. **Content is data.** Anything that originated in Z3–Z6 (model output, tool results, job
   artifacts, messenger text) is treated as untrusted input by Z1. It may be stored and shown, but it
   never becomes an instruction to the hub. A turn that read untrusted input is tainted
   ([../architecture.md#112-guards-on-every-turn](../architecture.md#112-guards-on-every-turn)).
6. **Result return path.** Results flow Z5 → object store (Z7) → hub (Z1) → pod (Z3) as a
   continuation turn, and Z3 → hub → channel (Z0) as events. Nothing flows directly from Z5 to Z3 or
   from Z3 to Z0.
7. **Grant issuance** happens only in Z1: turn tokens, job grants, offline grants, managed grants,
   delegation tokens. Z2 verifies; Z3–Z5 present.
8. **IdP status checks** happen only in Z1, through the `IdpStatus` adapter
   ([05-identity-and-security.md#56-idpstatus-adapter-and-the-background-start-check](05-identity-and-security.md#56-idpstatus-adapter-and-the-background-start-check)).

## 4.3 Contract inventory

| Contract | Between | Transport | Defined in |
|---|---|---|---|
| Runtime API v1 | agent pod (Z3) → hub (Z1) | HTTPS/1.1 or HTTP/2, JSON and NDJSON | this chapter, 4.5–4.7 |
| Gateway API (internal) | gateways (Z2) → hub (Z1) | HTTPS, JSON | this chapter, 4.8 |
| Turn token | hub → Z2, Z3 | JWT (ES256), 1–5 min | 4.8, [05-identity-and-security.md](05-identity-and-security.md) |
| Bundle API | pod → hub | HTTPS with ETag | 4.5, [09-registry-skills-mcp.md](09-registry-skills-mcp.md) |
| Memory API | Engine memory client → hub | HTTPS, JSON | [08-memory-and-knowledge.md](08-memory-and-knowledge.md) |
| Model gateway | pod, jobs → model gateway | OpenAI-compatible HTTP | [10-models-and-compute.md](10-models-and-compute.md) |
| MCP gateway | pod, jobs, external clients → MCP gateway | MCP Streamable HTTP | [09-registry-skills-mcp.md](09-registry-skills-mcp.md) |
| Job spec `kumoren.dev/job/v1` and job events | hub ↔ executors | in-release module calls, rows in PostgreSQL | [10-models-and-compute.md](10-models-and-compute.md) |
| Channel adapter | hub ↔ Mattermost, web UI | Mattermost REST and outgoing actions; Wisp/Mist HTTP + SSE | [07-team-agents-and-tasks.md](07-team-agents-and-tasks.md) |
| Admin and automation API | Z0 → hub | REST/JSON with OpenAPI | every chapter lists its endpoints; the OpenAPI document is an appendix |
| Hub-internal events | inside Z1 | `LISTEN/NOTIFY` as hints, Oban rows as durable work | 4.11 |

## 4.4 Conventions shared by every hub contract

- **Identifiers.** All ids are UUIDv7 strings with a type prefix: `agt_`, `trn_`, `chk_`, `apr_`,
  `job_`, `opk_`, `cal_`, `chn_`, `pod_`, `usr_`, `prc_`. Ids are opaque to clients; ordering by id is
  allowed only inside one type.
- **Time.** RFC 3339 with milliseconds and `Z`. Durations are integers with a unit suffix in the
  field name (`_ms`, `_s`).
- **Content.** `application/json` for requests and responses, `application/x-ndjson` for event
  streams. UTF-8 only. Maximum request body 1 MiB except snapshot and artifact uploads, which go to
  authenticated, size-limited streaming endpoints on the hub. Only the hub talks to S3.
  Browser events use `text/event-stream`; the pod event upload remains NDJSON.
- **Authentication.** Runtime API: `Authorization: Bearer *** credential>` on pod-level endpoints,
  `Bearer <turn token>` on turn-level endpoints. Gateway API: mTLS between Z2 and Z1 plus a gateway
  service token. Admin API: OIDC session cookie (browser) or a personal access token.
- **Protocol header.** Every request carries `Kumoren-Protocol: <major>.<minor>`; every response
  echoes the negotiated version. The major version is also in the path (`/v1`).
- **Epoch headers.** Turn-level requests carry `Kumoren-Hub-Epoch` and `Kumoren-Session-Epoch`
  copied from the turn; the hub rejects a mismatch with `stale_epoch` (4.12).
- **Idempotency.** Every mutating request carries `Idempotency-Key`. For runtime calls the key is
  derived (checkpoint id, turn id, operation key); for admin API calls the client generates it. The
  hub stores the key with a hash of the canonical request body for at least 24 hours; a repeat with
  the same key and the same hash returns the stored response; a repeat with a different hash returns
  `idempotency_key_conflict`. Authenticate and check current access and epochs before replay.
  Stored responses cannot reissue credentials, dispatch rights or permission to start a process.
- **Errors.** One envelope everywhere (4.9).
- **Pagination.** Cursor-based: `?after=<cursor>&limit=<n>`, `limit` ≤ 500; responses carry
  `next_cursor` or `null`.
- **Tracing.** W3C `traceparent` is accepted and propagated; the hub returns `trace_id` in every
  error.

## 4.5 Runtime API v1

The Engine in the `agent` container is the only client. The hub serves the Runtime API on a
dedicated listener and Kubernetes Service whose endpoints are only the current leader (4.11): a
standby replica is not Ready for this Service.

**Pod credential.** When the hub creates an agent pod for a wake, it generates a 256-bit random
pod credential, stores its SHA-256 hash with the pod uid and the wake id, and mounts it as a file
readable only in the `agent` container. The credential is valid for one wake; a new wake creates a
new credential. A credential presented from another pod uid, or after the wake ended, is rejected
with `pod_credential_invalid`.

### 4.5.1 Endpoints

| Method and path | Auth | Request | Response | Errors |
|---|---|---|---|---|
| `POST /v1/pods:register` | pod credential | `runtime_version`, `engine_version`, `protocol_versions` (list of `major.minor`), `features` (list), `pod_uid`, `restored_generation`, `view_digest` | `agent_id`, `wake_id`, negotiated `protocol`, `hub_epoch`, `session_epoch`, `restore` (signed filtered manifest, source generation, wake-bound hub handles and filtered digests; never the original archives, §8.4.5), `bundle_digest`, `limits` | `pod_credential_invalid`, `protocol_unsupported`, `runtime_version_blocked`, `stale_restore`, `hub_not_leader` |
| `GET /v1/pods/{pod_id}/control?after={seq}` | pod credential | long poll ≤ 25 s | list of control messages: `cancel_turn`, `bundle_changed`, `sleep_requested`, `epoch_changed`, `credential_rotated`, each with `seq` | `pod_credential_invalid`, `hub_not_leader` |
| `POST /v1/turns:next` | pod credential | `wait_s` (≤ 25), `last_turn_id` | `204` no work, or `200` turn: `turn_id`, `kind` (`input` or `continuation`), `checkpoint_id` (for continuations), `payload` (user input, recorded operation result or denial, job result or call result), `profile_version`, `bundle_digest`, `tool_profile_id`, `memory_banks`, `model` (endpoint id and model chosen by the user), `turn_token`, `token_expires_at`, `deadline_at`, `hub_epoch`, `session_epoch`, `taint` | `pod_credential_invalid`, `hub_not_leader`, `session_superseded` |
| `POST /v1/turns/{turn_id}/events` | turn token | NDJSON body, events with consecutive `seq` (4.7) | `{"acked_seq": n}` | `token_expired`, `stale_epoch`, `turn_cancelled`, `event_out_of_order`, `payload_too_large` |
| `GET /v1/turns/{turn_id}/events:ack` | turn token | — | `{"acked_seq": n}` | `token_expired`, `not_found` |
| `POST /v1/turns/{turn_id}:heartbeat` | turn token | `step_seq`, `state` (`model`, `tool`, `terminal`, `idle`) | new `turn_token`, `token_expires_at`, `cancel` (bool), `deadline_at` | `token_expired`, `stale_epoch`, `turn_cancelled`, `principal_revoked` |
| `POST /v1/turns/{turn_id}/checkpoints` | turn token, `Idempotency-Key: <checkpoint_id>` | `checkpoint_id` (client-generated), `kind` (`pending_approval`, `pending_job`, `pending_call`), `step_seq`, `tool_call_id`, `operation_key`, `params_hash`, `pre_result_ref` (opaque hub reference of the versioned pre-result transcript and committed `home` generation), `continuation_marker` (typed resume position for the next Engine invocation), kind-specific body (approval card fields, job spec, call target) | `201` with `checkpoint_id`, `approval_id` or `job_id` or `call_id`, `state`; for an already selected inline job only, `200 inline_result` with `job_id` and `outcome_ref` instead ([§10.14.3](10-models-and-compute.md#10143-inline-wait-converted-to-a-checkpoint)) | `stale_epoch`, `forbidden`, `quota_exhausted`, `operation_key_conflict`, `delegation_denied`, `checkpoint_conflict` |
| `POST /v1/turns/{turn_id}:finish` | turn token, `Idempotency-Key: <turn_id>` | `status` (`completed`, `paused`, `failed`, `cancelled`), `final_text_digest`, `home_generation` (snapshot generation committed for `KUMOREN_HOME`), `usage_summary`, `error` (if failed) | `200` with turn state | `stale_epoch`, `snapshot_not_committed`, `turn_cancelled` (accepted, state stays cancelled) |
| `POST /v1/snapshots:begin` | turn token or pod credential | `kind` (`home`, `work`), `size_bytes`, `sha256`, `base_generation`, `snapshot_request_id` (client-generated) | `generation`, authenticated hub `upload_url`, `expires_at`; repeat by agent, `snapshot_request_id` and kind returns the same reservation | `workspace_limit_exceeded`, `stale_epoch`, `idempotency_key_conflict` |
| `GET /v1/snapshots/by-id/{snapshot_request_id}` | current turn token or pod credential, same agent and scope | — | reservation or committed outcome (§6), no upload capability | `not_found`, `stale_epoch` |
| `POST /v1/snapshots/{generation}:commit` | turn token or pod credential | `snapshot_request_id`, `home_digest` and/or `work_digest`, `manifest` | `200` with published manifest pointer | `snapshot_digest_mismatch`, `snapshot_incomplete`, `stale_epoch` |
| `GET /v1/agents/{agent_id}/bundle` | pod credential, `If-None-Match` | — | `200` bundle manifest with digests, or `304` | `not_found`, `forbidden` |
| `POST /v1/processes` | turn token; `Idempotency-Key: <process_id>` | `process_id`, `owner_context`, `pod_uid`, `epoch` | `201` registration including `started_at`, `deadline` | `forbidden`, `stale_epoch`, `idempotency_key_conflict`, `busy`, `process_closed` |
| `DELETE /v1/processes/{process_id}` | pod credential; `Idempotency-Key: <process_id>` | same binding in pod identity and epoch headers | `204` including repeat | `not_found`, `stale_epoch` |
| `POST /v1/pods/{pod_id}:sleep-ready` | pod credential | `work_generation`, `background_processes` (count) | `200` (hub deletes the pod) or `409 busy` | `snapshot_not_committed` |

The semantics of snapshot generations (two archives, one manifest, pointer published only after
both digests are verified) are binding from [06-hermes-lifecycle.md](06-hermes-lifecycle.md);
this table fixes only the wire form.

### 4.5.2 Rules

- **Background process registry (§6).** Before launch, register a fresh runtime-generated
  `process_id` (not an OS PID). Match `owner_context` to the authenticated turn, `pod_uid` to
  the current wake and `epoch` to the hub/session epoch pair. Deny team shell. Serialize with
  sleep admission: no registration once draining. Persist the binding and Hub timestamps
  `started_at` (registration) and `deadline = started_at + runtime.background_max` (default 2 h).
  Reject caller-supplied timestamps. Arm a monotonic local cutoff from the remaining Hub time
  before launch, accounting for transit and clock uncertainty; do not launch if unbounded.
  Scope keys by method and path. Identical POST returns the same record; launch at most once,
  only with a live registration and time remaining. Keep closed IDs tombstoned throughout the
  wake and replay window. Return `409 process_closed` for POST after closure; a replay cannot
  reopen a registration. Neither retries, new turns, restart nor takeover reset the deadline.
- After exit or failed launch, DELETE even after turn expiry; check the registered pod and current
  epochs, not a caller-supplied owner. Unknown or foreign ID → `404`. On takeover reconcile
  surviving registrations against the revalidated pod before accepting cleanup under new epochs;
  never transfer a process to a replacement pod. At deadline enforce termination locally even if
  disconnected; the Hub requires confirmed exit or fences and removes the pod (§6). Retry lost
  deletes from the runtime on reconnect; absence of a count is not proof of exit.
  `:sleep-ready` returns `409 busy` for a nonzero count **or** any unresolved registration;
  retry after cleanup. A busy response is not a completed sleep to cache.

- **One turn at a time per agent.** The hub session actor of the agent hands out at most one turn;
  `turns:next` from the same agent while a turn is `running` returns `204` until the running turn
  ends, is cancelled or is declared lost.
- **A lost or superseded turn token is dead.** Events, ack, heartbeat, checkpoints and finish reject
  it with `stale_epoch` or `session_superseded`; no heartbeat extends it. Recovery starts only after
  the old pod is fenced or removed.
- **An expired turn token has one controlled refresh.** `heartbeat` may present the wake's pod
  credential; the hub returns a new turn token only while it is leader and the wake, session epochs
  and turn are current and not lost. Otherwise it returns `token_expired`; the runtime stops at the
  step boundary.
- **Effectful calls are serialized.** The Engine validates the entire proposed step before
  fan-out. At most one effectful call is allowed per invocation; mixed or parallel effects are
  rejected. The Engine binds the planned call before its effect, associates its operation
  key with the canonical final arguments, and yields if a wait is required (§6.7). A call without a binding, or
  with changed arguments, must not execute.
- **A checkpoint ends an isolated invocation.** The runtime stops tool dispatch and model calls,
  commits the versioned pre-result transcript and the `home` generation, and ends the Engine
  invocation after the checkpoint is acknowledged with `201`. Process death is not a checkpoint
  protocol; a pause without a clean yield is recorded as `failed` with `checkpoint_missing`. The
  native resume contract is [06-hermes-lifecycle.md §6.7](06-hermes-lifecycle.md#67-resume-api).
- **Continuation payloads** are delivered by the hub only from durable rows: an operation outcome or denial
  (05), a finished job joined to its checkpoint ([10-models-and-compute.md](10-models-and-compute.md),
  B07) or a completed delegated call ([07-team-agents-and-tasks.md](07-team-agents-and-tasks.md)).
  A continuation never executes an approved call: the MCP gateway records the outcome, and the
  runtime consumes it as a matched tool result.
- **Cancel.** The hub delivers `cancel_turn` on the control long poll within one second of the user
  pressing Stop; heartbeat responses repeat it. the Engine stops at the next step
  boundary, finishes with `status: cancelled`, and must not start a new external action after
  receiving it.
- **Token refresh.** Heartbeat every 30 s. The turn token lifetime is between 60 s and 300 s
  (setting `runtime.turnTokenTtl`, default 180 s); the heartbeat re-evaluates the principal (group
  membership, revocation, quota state) and returns a token with the current rights. A rights change
  therefore reaches a running turn within one heartbeat.

## 4.6 Turn lifecycle

| State | Entered when | Leaves to | Actor |
|---|---|---|---|
| `queued` | an input or continuation is accepted into the agent's mailbox | `dispatched`, `cancelled`, `deferred` | hub session actor |
| `deferred` | a background start check could not reach the IdP, or a quota reservation waits | `queued` (retry), `cancelled` (defer window exceeded) | hub |
| `dispatched` | `turns:next` returned the turn | `running` (first event or heartbeat within 30 s), `lost` | hub |
| `running` | first event or heartbeat | `paused`, `completed`, `failed`, `cancelled`, `lost` | pod |
| `paused` | acknowledged checkpoint and `finish: paused` or reaper confirmation of that committed yield | (terminal for this turn; a continuation is a new turn) | pod |
| `completed` / `failed` / `cancelled` | `finish` or hub cancel | terminal | pod or hub |
| `lost` | no heartbeat for 90 s, pod deleted, or the turn belongs to an older hub epoch after failover | terminal for the attempt, recorded as `interrupted`; at most one recovery turn after safe reconciliation (below) | hub reaper |

A lost attempt is marked `interrupted`. Every operation the lost turn started is in the
`operations` table (4.13) and is resolved by reconciliation (4.14) before any recovery is
considered. The hub creates at most one recovery turn, from the last acknowledged checkpoint, and
only when every operation has a final state (`succeeded`, `failed`, closed `not_performed`, `abandoned`), the
checkpoint generation is still current, and no retry, approval or unresolved effect remains. An
unknown effect, a missing checkpoint or a newer generation blocks recovery; the conversation stays
interrupted until reconciliation or a human resolves it. Recovery never replays an external
action; its payload states which operations were confirmed, failed or not performed.

Timing defaults: turn timeout 15 minutes of model and tool time (waiting on approvals and jobs
excluded), heartbeat 30 s, lost after 90 s without heartbeat, long poll 25 s.

## 4.7 Event schema

Every event in a turn stream is one JSON object per line with this envelope:

| Field | Type | Meaning |
|---|---|---|
| `v` | integer | event schema major version (1) |
| `seq` | integer | per-turn sequence, starts at 1, no gaps |
| `turn_id`, `agent_id` | string | owning turn and agent |
| `ts` | string | producer time, RFC 3339 |
| `type` | string | event type (below) |
| `hub_epoch`, `session_epoch` | integer | epochs from the turn; the hub drops events with a stale epoch |
| `trace_id`, `span_id` | string | OpenTelemetry context |
| `data` | object | type-specific fields |

Event types and their `data` fields:

| Type | `data` fields | Persisted by the hub |
|---|---|---|
| `token` | `text`, `channel` (`content` or `reasoning`), `message_index` | coalesced into the message record at `final`; not individually |
| `tool_call.started` | `call_id`, `server`, `tool`, `args_digest`, `args_preview` (redacted, ≤ 2 KB), `mutating` (bool), `operation_key` (for mutating calls) | yes |
| `tool_call.finished` | `call_id`, `status` (`ok`, `error`, `denied`, `approval_required`, `unknown_outcome`), `result_digest`, `truncated` (bool), `artifact_ref`, `duration_ms`, `error_code` | yes |
| `terminal.exec` | `command_class`, `exit_status`, `duration_ms`, `timed_out` | yes (no command text unless the team captures content) |
| `checkpoint` | `checkpoint_id`, `kind`, `step_seq` | mirror of the durable checkpoint |
| `approval.request` | `approval_id`, `operation_key`, `params_hash`, `request_version`, `deadline_at` | mirror; the card itself is the durable approval row |
| `job.submitted` | `job_id`, `operation_key`, `wait` (`inline` or `checkpoint`) | yes |
| `call.started` | `call_id`, `chain_id`, `parent_call_id`, `target_agent_id`, `depth` | yes |
| `artifact` | `artifact_digest`, `name`, `media_type`, `size_bytes`, `saved` (bool) | yes |
| `usage` | `request_id`, `endpoint_id`, `model_requested`, `model_actual`, `route`, `input_tokens`, `output_tokens`, `cache_read_tokens`, `reserved_cost`, `settled_cost` | the authoritative row comes from the model gateway; this event is for the UI |
| `notice` | `code` (`model_busy`, `token_refresh`, `unsaved_files`), `retry_after_s`, `text` | no |
| `final` | `status`, `text_digest`, `message_count` | yes |
| `error` | `code` (from 4.9), `message`, `retryable` | yes |

Rules:

- The hub acknowledges events by `seq`. After a broken upload the runtime asks
  `GET /v1/turns/{turn_id}/events:ack` and resends from `acked_seq + 1`. The hub discards
  duplicates by `(turn_id, seq)`; a gap returns `event_out_of_order` with the expected `seq`.
- The web UI and the Mattermost adapter consume a projection of these events from durable hub rows; the browser uses
  SSE. A browser that reconnects requests the projection from a cursor and gets the full state of
  the turn without re-sending any approval (the approval card is a durable row, not a replayed
  event).
- Consumers must ignore unknown event types and unknown fields. Producers must not send event types
  that are not in the negotiated feature list (4.10).
- Raw tool arguments, raw tool results and terminal command text are never in the stream unless a
  team policy enables content capture; previews are redacted by the secret and personal-data scanner
  before leaving the pod.

## 4.8 Gateway API and turn token

Gateways call the hub on an internal listener (mTLS, gateway service token). These calls are part
of the contract surface because they carry the online checks of 4.12.

| Method and path | Caller | Request | Response | Errors |
|---|---|---|---|---|
| `GET /internal/v1/jwks` | all gateways | — | signing keys of turn tokens, with `kid` | — |
| `GET /internal/v1/revocations?after={seq}` | all gateways (long poll) | — | revoked `jti`, revoked principals, `principal_version` bumps | — |
| `POST /internal/v1/mutations:authorize` | MCP gateway, compute MCP server, memory API, channel adapter | turn token, `operation_key`, `params_hash`, `action`, `resource`, `attempt_id`, `request_version`, `approval_id` (when applicable) | `decision` (`allow`, `deny`, `approval_required`), `mutation_grant` (signed, 30 s, bound to attempt, key, hash, version and epochs), `idempotency_class` | `stale_epoch`, `principal_revoked`, `forbidden`, `approval_stale`, `operation_key_conflict` |
| `POST /internal/v1/operations/{operation_key}:result` | same callers | `attempt_id`, `outcome` (`succeeded`, `failed`, `unknown`), `receiver_ref`, `error_code` | `200` | `not_found` |
| `POST /internal/v1/credentials:materialize` | MCP gateway or authorized dispatcher | `mutation_grant` (writes), turn token (ordinary reads) or `probe_id` (reconciliation only, §4.14), narrowed selector, `connection_id` (null for credential-free dispatch) | dispatch acknowledgement with `send_deadline` for writes and, if needed, short-lived access token for one upstream call | `forbidden`, `credential_revoked`, `reauthorization_required` |
| `POST /internal/v1/usage:reserve` | model gateway | turn or job token, `request_id`, input bound, output cap, model and price version | `reservation_id`, `max_tokens` | `quota_exhausted`, `stale_epoch` |
| `POST /internal/v1/usage:settle` | model gateway | `request_id`, `reservation_id`, evidence revision and proof, observed usage, `model_actual`, `route`, `status` | `200` | `idempotency_key_conflict` (one charge per `request_id`, §10.7.4) |
| `POST /internal/v1/audit:append` | all gateways | batch of audit events | `200` | — (idempotent by `event_id`) |

**Turn token claims** (JWT, ES256, `typ: kumoren-turn+jwt`):

| Claim | Meaning |
|---|---|
| `iss`, `aud` | the hub installation; audience is a list of gateways |
| `sub` | agent id |
| `act` | Tagged root identity: `human` with issuer/subject hash, `service_agent` with service ID or `team_grant` with opaque grant ID. `sub` inside `act` carries that kind’s identifier. Bind to the immutable root payer (§10.7); reject unknown kinds, including during mixed-version rollout. |
| `kch` | delegation: `chain_id`, `call_id`, `depth`, payer principal |
| `tid` | team ids in effect for this turn |
| `scp` | resolved tool scopes |
| `mdl` | allowed model endpoint and model (the user's explicit choice) |
| `mem` | memory banks and operations |
| `tnt` | taint flag |
| `hep`, `sep` | hub epoch and session epoch at mint time |
| `pv` | principal version at mint time |
| `jti`, `iat`, `exp` | unique id, issue time, expiry (≤ 5 min) |

Gateways verify the signature, audience and expiry locally for **read** operations and model calls.
A local check proves only that the token was valid when minted; it does not prove that the hub
epoch, the principal or the grant is still current. Therefore every **mutation** additionally goes
through `mutations:authorize` (4.12). Model calls are not mutations of external state but they spend
budget; they go through the online reservation of [10-models-and-compute.md](10-models-and-compute.md).

## 4.9 Error catalogue

All hub contracts return errors in one envelope:

```json
{"error": {"code": "stale_epoch", "message": "hub epoch 41 is older than 42",
  "retry": "never", "retry_after_ms": null, "details": {"current_hub_epoch": 42},
  "trace_id": "4bf92f3577b34da6a3ce929d0e0e4736"}}
```

`retry` is one of `never` (do not repeat this request), `same_key` (repeat with the same
idempotency or operation key), `after` (repeat after `retry_after_ms`), `refresh` (obtain a new token
or epoch, then repeat), `reconcile` (do not repeat; start reconciliation, 4.14).

| Code | HTTP | Meaning | `retry` | Client action |
|---|---:|---|---|---|
| `invalid_request` | 400 | schema or value error | `never` | fix the request; runtime reports a bug |
| `unauthenticated` | 401 | no or bad credential | `never` | re-register (pod) or sign in (user) |
| `token_expired` | 401 | turn token expired | `refresh` | heartbeat; if the heartbeat also fails, stop at the step boundary |
| `pod_credential_invalid` | 401 | credential not for this pod or wake | `never` | exit; the hub recreates the pod |
| `forbidden` | 403 | `Authorizer` denied | `never` | show the reason; the agent continues without the action |
| `principal_revoked` | 403 | the human or the owner of a service agent is disabled or revoked | `never` | stop the turn; no continuation |
| `approval_required` | 403 | the action needs a human answer | `never` | create a `pending_approval` checkpoint |
| `approval_stale` | 409 | the approval does not match the current request version, parameters hash or deadline | `never` | create a new approval request |
| `approval_already_answered` | 409 | the card was answered, expired or cancelled before this answer (first valid write wins) | `never` | show the stored decision, identity and time |
| `self_approval_forbidden` | 403 | requester and approver would be the same human for a decision that needs a second person | `never` | route to another approver |
| `background_disabled` | 409 | no healthy `IdpStatus` adapter; schedules, offline grants and background continuations are off | `never` | admin fixes the adapter and reruns postflight |
| `credential_revoked` | 403 | the tool connection or service credential was revoked | `never` | user reconnects the tool |
| `reauthorization_required` | 403 | the upstream refused the stored refresh token | `never` | user reconnects the tool via OAuth |
| `credential_unavailable` | 503 | the vault cannot unwrap the credential (KMS unreachable) | `after` | wait; operator restores KMS |
| `delegation_denied` | 403 | call would exceed depth, revisit an agent, target a personal agent, or cannot be narrowed | `never` | report the denial reason to the caller |
| `not_found` | 404 | resource absent or not visible | `never` | — |
| `stale_epoch` | 409 | hub or session epoch moved on | `refresh` | runtime: stop the turn; gateway: deny the mutation |
| `session_superseded` | 409 | another pod or session owns this agent | `never` | exit |
| `turn_cancelled` | 409 | the turn was cancelled | `never` | finish with `cancelled` |
| `operation_key_conflict` | 409 | same operation key, different parameters hash | `never` | runtime bug or tampering; audit |
| `idempotency_key_conflict` | 409 | same idempotency key, different body | `never` | client bug |
| `checkpoint_conflict` | 409 | a different checkpoint already exists for this step | `never` | finish with the existing checkpoint |
| `event_out_of_order` | 409 | gap in event `seq` | `same_key` | resend from `expected_seq` |
| `snapshot_digest_mismatch` | 409 | uploaded object does not match the declared digest | `same_key` | re-upload the archive |
| `snapshot_not_committed` | 409 | a turn or sleep cannot finish before the snapshot pointer is published | `same_key` | commit, then repeat |
| `precondition_failed` | 412 | ETag or version mismatch | `refresh` | re-read, then decide |
| `payload_too_large` | 413 | body over 1 MiB or artifact over limit | `never` | store as artifact |
| `workspace_limit_exceeded` | 413 | snapshot over workspace limit | `never` | user action: reset workspace or delete files |
| `unsupported_capability` | 422 | model endpoint lacks tool calling or streaming | `never` | show the limitation; no silent model change |
| `protocol_unsupported` | 426 | runtime protocol outside the window | `never` | hub marks the runtime pin out of support |
| `runtime_version_blocked` | 426 | runtime image blocked by an operator | `never` | exit; the hub uses the global image on next wake |
| `stale_restore` | 409 | wake, source or view binding expired or mismatched | `never` | destroy pod; repeat filtering on a fresh wake |
| `quota_exhausted` | 429 | budget or quota reached | `never` | show the limit; ask the user or admin |
| `rate_limited` | 429 | per-principal rate limit | `after` | wait |
| `model_busy` | 429 | provider 429 after bounded wait or with uncertain billing | `never` | no automatic resend; show busy and cost status (§10) |
| `process_closed` | 409 | registration closed or expired | `never` | do not launch |
| `busy` | 409 | process registration or sleep conflicts with pod state | `after` | reconcile pod state first |
| `target_busy` | 429 | delegated target's bounded queue is full | `never` | caller gets a controlled denial |
| `internal` | 500 | hub bug | `same_key` | retry with backoff, max 3 |
| `upstream_error` | 502 | upstream returned an error | depends on idempotency class (4.13) | — |
| `outcome_unknown` | 502 | upstream did not confirm the outcome of a mutation | `reconcile` | never repeat blindly |
| `hub_not_leader` | 503 | request reached a standby or a fenced leader | `after` | reconnect through the Service |
| `idp_unavailable` | 503 | `IdpStatus` timed out or failed | `after` | background start deferred |
| `upstream_timeout` | 504 | upstream did not answer in time | as `upstream_error` for reads; `reconcile` for mutations | — |
| `memory_unavailable` | 503 | the configured memory service cannot answer | `after` | restrict audience |
| `acl_widening_denied` | 403 | publishing would expose content whose source ACL the team does not satisfy | `never` | assign steward |
| `signature_invalid` | 422 | source or registry signature fails verification | `never` | keep previous version |
| `eval_gate_not_passed` | 409 | label move without a passed gate for this digest | `never` | run gate |
| `selector_violation` | 403 | tool arguments fall outside the narrowed selector | `never` | narrow arguments |
| `model_not_selected` | 409 | no selection | `never` | select a model |
| `model_not_allowed` | 403 | policy denial | `never` | choose permitted model |
| `model_unavailable` | 409 | selection unavailable | `never` | choose available model |
| `terminal_unavailable` | 503 | terminal missing | `after` | restore terminal; no fallback |

Generate UI texts from this core and declared domain extensions in the same contract bundle.
Fail CI on unmapped API/event codes, conflicting mirrors or missing localized actions.
Install diagnostics (§12) and job outcomes such as `budget_exceeded` are separate enums.

The same codes are used in `tool_call.finished.error_code`, in `error` events and in the admin API,
so the UI has one table of human-readable texts.

## 4.10 Versioning and compatibility

| Contract | Version carried in | Change rule | Support window |
|---|---|---|---|
| Runtime API | path `/v1`, header `Kumoren-Protocol: 1.minor` | additive within a major: new optional fields, new endpoints, new event types behind a feature flag | hub release R speaks the runtime protocol minors of R and R−1 |
| Event schema | `v` in each event, `features` negotiated at register | new types only when the hub listed the feature in `pods:register` | as Runtime API |
| Turn token | `typ`, claim set | new claims additive; a claim that must be understood is listed in `crit` and gateways reject unknown `crit` | gateways of R and R−1 |
| Gateway API | path `/internal/v1` | additive | gateways of R and R−1 against hub R |
| Admin API | path `/api/v1`, OpenAPI document | additive only; no removal inside v1; `Deprecation` and scheduled `Sunset` headers | v2 by ADR, coexist at least two distribution releases ([18.7](18-repositories.md)) |
| Database schema | migration version | expand → migrate → contract; contract only in the release after the expand | readiness of release R−1 must accept the expanded schema of R |
| Job spec | `apiVersion: kumoren.dev/job/v1` | additive; unknown fields rejected at submit (strict) | v1 for all of the 1.x series |
| Snapshot manifest | `manifest_version` | additive; a restoring runtime rejects unknown required fields | runtimes of R and R−1 restore manifests written by either |

Negotiation: `pods:register` sends all protocol versions the runtime supports; the hub picks the
highest common one and the intersection of features. If there is none, the hub answers
`protocol_unsupported`, the pod exits, and the hub records the runtime pin of that team as out of
support and shows it in the runtime rollout screen
([06-hermes-lifecycle.md](06-hermes-lifecycle.md)). The hub never silently falls back to another
runtime image; the operator moves the pin.

Rolling upgrade order is fixed: database expand migration → hub (standby first, then leader
handover) → gateways → agent pods on their next wake. Rollback reverses the order and is allowed
while the contract migration has not run ([13-operations-and-recovery.md](13-operations-and-recovery.md)).

## 4.11 Hub leadership and sessions

This section closes the first half of B06.

### 4.11.1 Connection classes

The hub uses three classes of PostgreSQL connections. Mixing them is a defect.

From v1 the hub and Engine use Gleam on BEAM/OTP (`gleam_otp` supervision). Typed states and
exhaustive transitions catch invalid changes during agent-assisted development before startup;
they do not replace decoding or transactional fences. The three-day window is for measurements
only, not stack selection ([Gleam probe](gleam-probe.md), [Oban probe](oban-probe.md)).
Ecto SQL/Postgrex is the only PostgreSQL bridge. The `hub` and `oban` schemas share a database;
Hindsight uses a separate database and never participates in a hub commit.

| Class | Count per replica | Path | Used for |
|---|---:|---|---|
| Leadership session | 1 | **direct** to the primary, never through a pooler | the session-level advisory lock and the leadership keepalive |
| Listener session | 1–2 | **direct** to the primary | `LISTEN` (Postgrex notifications), and Oban's notifier when it uses PostgreSQL |
| Transactional pool | configurable, default 20 | direct or through a transaction-mode pooler | all queries and mutations, each in a transaction that carries the epoch check |

A session-level advisory lock and `LISTEN` belong to a server session. Through a transaction-mode
pooler the server session behind a client changes between transactions, so a lock may be held by
a connection nobody controls and notifications may go to nobody. The installer therefore requires a
separate direct endpoint (`database.directUrl`) whenever `database.url` points at a pooler, and the
external preflight verifies that the direct endpoint holds an advisory lock across two transactions
and receives a `NOTIFY` ([12-installation.md](12-installation.md)). The pooled connections use
unnamed prepared statements so that they work through a transaction-mode pooler.

### 4.11.2 Leadership

- One row `hub_leadership(id = 1, epoch bigint, holder text, acquired_at timestamptz)`.
- A replica becomes leader by `pg_try_advisory_lock(<installation lock key>)` on its leadership
  session, and then, on the same session, `UPDATE hub_leadership SET epoch = epoch + 1, holder = $1,
  acquired_at = now() RETURNING epoch`. The returned value is the new **hub epoch**.
  This exclusive epoch publication is not a shared-fence holder. Give its single UPDATE a
  separate 6 s budget (drain plus publication); on timeout or uncertain commit stay fenced,
  close the leadership connection and reacquire from scratch.
- The standby tries the lock every 2 s.
- The leader runs a keepalive on the leadership session every 2 s (`SELECT 1` with a 2 s statement
  timeout). The server side has `tcp_keepalives_idle = 5`, `tcp_keepalives_interval = 2`,
  `tcp_keepalives_count = 3` for these sessions (set per connection), so PostgreSQL releases the lock
  of a vanished leader within about 11 s.
- **On session loss the leader stops dispatching.** If one keepalive fails or the leadership session
  closes, the leader enters `fenced` immediately: it stops answering `turns:next` (returns
  `hub_not_leader`), pauses Oban dispatch queues, stops session actors from handing out turns,
  refuses `mutations:authorize` and dispatch claims, marks itself not Ready, and restarts its leadership supervisor. A
  fenced replica may become leader again only through a fresh lock acquisition, which increments the
  epoch.
- The listener session is not a leadership signal. Its loss does not fence the leader; it triggers
  reconnect and a catch-up scan (4.11.3).

### 4.11.3 Notifications are hints

Use [glubsub](https://hexdocs.pm/glubsub/) for local typed hints only. Never cluster
agent sandboxes. [glyn](https://hexdocs.pm/glyn/) over syn would require a trusted BEAM
cluster and explicit N/N−1 decoders; defer it. Neither is an event log. Between Hub
replicas commit LISTEN before taking a fresh journal snapshot; buffer notifications,
replay after the acknowledged cursor, then drain and reread. Serialize per-stream
sequence assignment under a row lock through commit; an allocated SQL sequence alone
can skip late commits. Deduplicate by event ID, advance only a contiguous processed
prefix and require authorized resync after retention expiry. Reject incompatible
versions without advancing. Test disconnects during replay, overlapping snapshots,
missing hints and incompatible envelopes ([ordering probe](gleam-probe.md)).

`NOTIFY` wakes session actors and Oban queues faster; it never carries the only copy of anything.
Every notified fact also exists as a row (mailbox entry, Oban job, approval, job event) with a
monotonic sequence. After the listener reconnects, and every 30 s regardless, each consumer scans its
rows above the last processed sequence. A lost notification therefore delays work by at most the
scan interval and loses nothing.

### 4.11.4 Oban under leadership

Only the leader starts Oban OSS dispatch, scheduling and pruning. Oban peer election is internal
maintenance coordination, not authority over domain writes. On loss of leadership stop fetching,
fence in-flight workers and stop the local Oban instance. Reconcile outstanding domain rows
on takeover, including exhausted or stranded jobs. Notifications use the listener class.

The thin Elixir FFI implements `Oban.Worker` → Gleam `Dynamic` → explicit decoder → `Result`.
Decode a versioned command with identifiers, not secrets or authority. Reject malformed or unknown
versions permanently and alert; reload domain state for valid work. Map completed or already
applied work to success, transient errors to bounded retry (§4.15), permanent failures to a
recorded terminal decision. A stale worker rolls back and stops; the leader recovers pending work.

For every state change that schedules work the bridge opens one `Repo.transaction` and executes
parameterized SQL (including §4.12 locks, expected-state CAS, domain uniqueness and audit) and
`Oban.insert` on the **same Repo, connection and BEAM process**. Roll back on any error, including
an error return from insertion; no spawned task, second pool, after-commit enqueue or custom queue.
Return success only after commit. A duplicate job must re-read the durable operation and attempt;
Oban uniqueness is not an execution fence. Perform network I/O outside transactions. The exact Oban
configuration is verified in the ADR-0018 slice and in the queue checks of
[14-performance-and-quality.md](14-performance-and-quality.md) (re-election, subscription
recovery, a database break during submit, counted lost and duplicated external effects — the target
is zero).

### 4.11.5 Failover sequence

| Step | Old leader | PostgreSQL | Standby | Bound |
|---|---|---|---|---|
| 1 | leadership session breaks or keepalive fails | — | — | t0 |
| 2 | fenced: stops dispatch and mutation authorizations | releases the lock when it detects the session gone | tries the lock every 2 s | ≤ 2 s on the leader side |
| 3 | old transactions must finish before epoch publication or abort | release advisory lock; drain `FOR SHARE` holders before epoch UPDATE | acquire lock, increment epoch and commit | 11 s detection + 2 s polling + 5 s drain + 1 s publication |
| 4 | — | — | load actors for dispatch, resume Oban, become Ready for the runtime Service | 6 s |
| 5 | — | — | reconciliation sweep: honor committed yields; other running turns of the old epoch → `lost` (attempt `interrupted`); expire unclaimed grants; operations in `dispatched` → reconcile (4.14); no recovery turn before reconciliation finishes | starts immediately; does not block dispatch of unrelated agents |
| 6 | pods reconnect (connection reset or `hub_not_leader`), call `pods:register` again and receive the new epochs after revalidation; stale restore bindings force a new wake | — | — | client backoff 0.5–5 s |

Budget from t0 to dispatch of an unrelated ready turn: 11 + 2 + 5 + 1 + 6 + 5 = 30 s,
including reconnect and first handoff within the last 5 s (cap jitter accordingly). Local
fencing overlaps detection. This is a measured [target](14-performance-and-quality.md), not
an availability guarantee. If lock release, rollback, watchdog or readiness is slow, miss the
target and alert; never dispatch before epoch commit. Every turn handoff requires a fenced
transaction. An already accepted external attempt is separate (§4.14).

### 4.11.6 Session actors and session epoch

Each active agent has one session actor on the leader. Its **session epoch** (`agents.session_epoch`)
increments when a new actor takes the agent after failover, when the user presses "Force reset
session", when the pod is replaced, and when an operator deletes or suspends the agent. The session
epoch is in the turn token (`sep`) and in the `Kumoren-Session-Epoch` header. A pod or gateway that
presents an older session epoch is fenced exactly like an old hub epoch.

## 4.12 Epoch-checked mutations

This section closes the second half of B06. A **mutation** is any state change inside the hub
(mailbox, approvals, grants, jobs, memory writes, snapshot pointers) or outside it (tool calls
classified mutating, outbound messenger posts, job submission, memory publication).

**Inside the hub,** every domain mutation takes these locks after setting the timeouts below
(the epoch publisher itself uses the exclusive UPDATE in §4.11.2):

```sql
SELECT epoch FROM hub_leadership WHERE id = 1 FOR SHARE;
SELECT session_epoch FROM agents WHERE id = $1 FOR SHARE;  -- when an agent is involved
```

and aborts with `stale_epoch` if either differs from the value the caller holds. `FOR SHARE` makes a
new leader's epoch increment wait until in-flight checked transactions end, so no transaction that
passed the check can commit after a newer epoch is visible. Before the first lock, set and verify
`SET LOCAL statement_timeout = '2s'` and `SET LOCAL idle_in_transaction_session_timeout = '2s'`
on every fenced transaction, pooled or direct. Neither bounds total lock time. On PostgreSQL 16+
require the independent [§11 watchdog](11-company-infrastructure.md): measure from transaction
start, terminate the verified backend at 4 s, budget 1 s for detection, termination and lock release
(5 s total). No network calls inside the fence. If enforcement cannot be verified, block fenced
writes and takeover; cancellation of a single statement is insufficient.

**Outside the hub,** the gateway that would perform the mutation calls `mutations:authorize` before
contacting the upstream. The hub:

1. verifies the turn token signature and expiry, and that `hep` and `sep` equal the current epochs;
2. checks that the `jti` is not revoked and the principal version has not moved to a state that
   revokes the principal (05);
3. re-runs `Authorizer.check(principal, action, resource, context)` with current data — group
   membership, grants, delegation narrowing, taint;
4. if the action needs approval, checks the bound approval: same `operation_key`, same
   `params_hash`, same `request_version`, not past its deadline, answered `once` (unused) or within a
   valid `session` scope or a managed grant ([05-identity-and-security.md](05-identity-and-security.md));
5. in one fenced transaction locks the operation and authority, checks the expected attempt and
   state, consumes the unused `once` by CAS if applicable and records `authorized` and the audit
   event. For a retry, §4.14 governs the authority source. Return a single-use signed `mutation_grant` valid for 30 s bound to that attempt,
   actor, epochs, key, request version and hash. A lost response never restores `once`.

Before sending, the gateway claims dispatch online with this grant (`credentials:materialize`
also performs this claim for credentialed writes; use the same endpoint with no connection for
credential-free writes). Under the same locks recheck expiry, epochs, current rights, cancellation,
original binding and live grant or matching consumption receipt. CAS `authorized → dispatched`
before releasing credentials or permission to send. Only the winner may send, once, without
transport retries. A lost claim response is ambiguous, never a second permission. The binding,
send deadline and revocation semantics in §4.14 apply even to the first network write.

Only the gateway that executes the call presents `approval_id` with `operation_key` and
`params_hash` to `mutations:authorize`. A continuation after `pending_approval` carries the outcome
that gateway recorded; neither the runtime nor the resumed Engine invocation presents an approval
or executes the call again. On approval the hub queues one gateway work item keyed by the
operation and attempt, not a runtime wake. It mints a fresh, gateway-only turn credential for the original
actor and payer, restricted to that operation and current epochs, after rechecking the stored
scope against current rights. Never reuse an expired pod token or widen the original scope.
A terminal result or denial unlocks continuation; an ambiguous dispatch goes to §4.14
reconciliation. A duplicate decision returns the recorded state, not a second grant.

## 4.13 Operation keys

An **operation key** is the idempotency key of one external action. It is stable across every retry,
recovery turn and failover for the same logical action, and different for different actions.

- **Assignment.** Before any effect the Engine assigns `opk_<uuidv7>` to a validated plan and
  registers its immutable binding with the hub. Platform-originated actions use the same ledger.
  A checkpoint, when required, also binds the canonical digest in the hub, never just in local state. A model
  tool call id alone is not a key, and at most one effectful call is allowed per invocation; a
  mixed batch is rejected. A resumed or recovered turn reuses the recorded key. Job submissions
  use the `idempotency_key` of the job spec as the operation key.
- **Binding.** The pair `(subject, operation_key)` is unique in the `operations` table, together with
  `params_hash` = SHA-256 of the canonical JSON (sorted keys, no insignificant whitespace) of the tool
  name, server and arguments, and the checkpoint binding of agent, session, original turn, tool call
  id/ordinal, tool and authority. A second use of the key with a different hash is
  `operation_key_conflict` and an audit event.
- **Propagation.** The key is sent to the upstream when the upstream supports an idempotency
  mechanism (`Idempotency-Key` header, a client reference field, a job `idempotency_key`).
- **Idempotency class.** Each mutating tool declares a class in the registry
  ([09-registry-skills-mcp.md](09-registry-skills-mcp.md)): `keyed` (receiver deduplicates by our
  key), `natural` (repeating the call is harmless: put, set state to a value), `reconcilable`
  (receiver is not idempotent but offers a way to find the effect, e.g. search by a marker carrying the
  key), `none` (neither). Tools without a declaration are treated as `none`.

Operation states:

| State | Meaning | Next |
|---|---|---|
| `planned` | key assigned | `awaiting_approval`, `authorized`, `abandoned` |
| `awaiting_approval` | initial or fresh decision required; wait through online authorization | `authorized` after approval and online check; on refusal or expiry `abandoned` if no possible effect, otherwise `needs_human` |
| `authorized` | unused dispatch grant | `dispatched`, `expired` (timeout, cancellation or epoch change before claim) |
| `expired` | no dispatch claim for this attempt | `retry_pending` or stop under the rules below |
| `dispatched` | exclusive send claim committed; request may have left | `succeeded`, `failed`, `unknown` |
| `succeeded` / `failed` | confirmed outcome for the logical action | terminal |
| `unknown` | possible send without definitive outcome | `reconciling` |
| `reconciling` | resolve under §4.14 | `succeeded`, `not_performed`, `retry_pending`, `needs_human` |
| `not_performed` | absence proven for all attempts | close as final or enter `retry_pending` before closure |
| `needs_human` | unresolved; no sending | `succeeded` or `not_performed` on verified resolution |
| `retry_pending` | same logical action, new attempt | `awaiting_approval` for spent `once`, `authorized` after live reauthorization, or stop |
| `abandoned` | closed without a possible effect | terminal |

## 4.14 Reconciliation on unknown outcome

**Acceptance is not effect.** The commit of the online `authorized → dispatched` claim (§4.12)
is the acceptance point. Serialize claims with revocation and epoch changes. Revocation first:
no claim, credential or send. Claim first: list outstanding attempts at revocation under the
visibility rules below, stop new claims, signal cancellation and reconcile anything unconfirmed
as `unknown`. Never infer failure from a missing send log. A replacement leader cannot inherit
permission to send.

Bind `send_deadline` to the earliest of grant expiry (30 s from authorization), credential expiry
and action deadline (ignore absent deadlines). Never extend it. Immediately before I/O check remaining time and abort on
expiry, uncertain clock, known cancellation, revocation or lost leadership. Bound transport time
by the remaining interval. A pause after the last check or an in-flight packet can still cause a
late effect. For a strict cutoff require the receiver to atomically validate the current authority
version and epochs against revocation and takeover, and the deadline, **at effect commit**.
Reject this write class without that fence; neither deduplication nor a signed token suffices.

**Recovery overrides retries.** Apply [§13](13-operations-and-recovery.md) before this table,
including after PITR before the operation existed. Until recovery gates clear, block every replay
and equivalent new submission, even with a new key. No business-service probes in isolation.
Neither restored `once` nor restored access restarts work.

Class determines **safety**, not authority. The Gleam transition function matches typed operation
state and event and returns `Result` with the next state and required work or a rejection. Unknown
wire states fail closed. Persist the transition with the prior state, attempt and epochs as guards.

| Class | On unknown outcome | Who |
|---|---|---|
| `keyed` | `retry_pending` with the same key only within the receiver's verified deduplication window for the entire retry interval; otherwise `needs_human` | gateway |
| `natural` | `retry_pending` only if identical parameters and current preconditions still guarantee the same effect; otherwise `needs_human` | gateway |
| `reconcilable` | **no retry.** Run the tool's reconcile probe (declared in the registry: a read call and a match rule on the operation key) at 10 s, 60 s and 5 min. Effect found → `succeeded`. Effect authoritatively absent after the last probe → `not_performed`, then optionally `retry_pending` with the same key; inconclusive or pending sends → `needs_human` | hub reconciler (Oban worker) |
| `none` | **no retry, no probe.** Move to `needs_human`; subject to disclosure checks, show the initiator a reconciliation card with the action, parameters, time and upstream; the human marks "happened", "did not happen, repeat" (verified absence, new approval, same key) or "did not happen, drop" | hub, human |

**Probe and disclosure are separate decisions.** Before each read-only probe intersect the
original read ceiling and selector with current rights of the original subject, including group,
connection and object access (§9.3.2). For a probe outside a turn the Hub binds a single-use
`probe_id` to the authorized dispatcher, reconciling attempt, registered read method, exact
arguments, selector, epochs and short expiry (at most 30 s). At `credentials:materialize`,
recheck live access and consume that binding online even for credential-free probes. No write
or general read token is issued. No read authority or unavailable check: no external call,
no substitute service identity; keep unresolved work in `needs_human`. A trusted matching receipt
can establish the effect without a probe, not restore access. Before each disclosure independently
check the viewer's current rights within the original scope, including old cards, API responses,
SSE replay and continuation payloads. Suppress parameters, links and results on denial; only a
separately authorized operator may see the minimal alert: safe ID, time and “The action may have
occurred. Retry blocked.” A read grant never authorizes another write.

Binding rules:

- Keep the actor, payer, target/version, authority ceiling, parameters, checkpoint, logical ID and
  key fixed. Allocate a distinct attempt ID; never reset history or counters across jobs or leaders.
  Limit to three authorized attempts total (including the first), with 1 s then 2 s backoff.
  Never overlap senders. Absence requires positive evidence and exclusion of late sends; a timeout,
  missing search hit or human request alone is not evidence. If safety is uncertain, stop.
- For **every** retry require fresh `mutations:authorize` and current policy. After consuming
  `once`, issue a new card and wait for a new decision even after proven pre-send failover.
  Never substitute a standing grant for that decision. A prior session or managed grant must still
  be live, in scope and rechecked. No retry on revocation, changed binding or cancellation.
- On stop or exhaustion preserve any unresolved earlier attempt as `needs_human`, never as a
  denial or failure implying no effect. Otherwise close without execution. Only a final resolution
  releases the checkpoint, once; an unanswered retry card cannot resume the Engine.

1. Blind retry of a mutation whose class is `reconcilable` or `none` is forbidden everywhere —
   runtime, gateway, Oban worker and recovery turn.
2. Reconciliation runs before the recovery or continuation turn of the affected agent gets its
   payload, and no recovery or continuation is enqueued while an operation is nonterminal, including `unknown` or
   `needs_human`; recovery follows 4.6. Reauthorize before delivering any final state.
3. After hub failover, the new leader moves every operation of the old epoch in `authorized` to
   `expired` (pre-claim only; apply the retry gate) and every operation in `dispatched` to `unknown`, then applies the table above.
4. Messenger posts are `reconcilable`: the adapter writes the operation key into the post's `props`
   (Mattermost posts accept arbitrary props), and the probe searches the target channel for a post
   with that key since the dispatch time. The pilot cutover dedup uses the same mechanism
   ([15-pilot-and-rollout.md](15-pilot-and-rollout.md)).
5. Job submission is `keyed` by the job spec `idempotency_key`; the join of a finished job with its
   checkpoint is specified in [10-models-and-compute.md](10-models-and-compute.md) (B07).
6. Every transition of an operation is an audit event with `operation_key`, `params_hash`, actor,
   epoch and outcome.

## 4.15 Retry rules

| Call | Retry on | Backoff | Key | Limit |
|---|---|---|---|---|
| `pods:register`, control long poll, `turns:next` | network error, `hub_not_leader`, 5xx | 0.5 s doubling to 5 s, full jitter | — (reads or idempotent) | unlimited while the pod lives |
| `events` upload | network error, 5xx | 0.2 s doubling to 5 s | resume from `acked_seq` | until the turn token expires |
| `heartbeat` | network error, 5xx | 1 s, 2 s, 4 s | — | until token expiry; then stop at the step boundary |
| `checkpoints` | network error, 5xx | 0.5 s doubling to 5 s | `checkpoint_id` | until token expiry; then read back by ID; honor committed pauses, fail confirmed absence with `checkpoint_missing` and no recovery; block on uncertainty |
| Process registration / exit | network error, 5xx | 0.5 s doubling to 5 s | `process_id` per method | POST until turn expiry; DELETE until acknowledged or pod removed; revalidate on takeover |
| `finish`, `sleep-ready` | network error, 5xx | 0.5 s doubling to 5 s | `turn_id` / `wake_id` | until success or pod termination |
| `snapshots:begin`, `commit` | network error, 5xx, `snapshot_digest_mismatch` | 1 s doubling to 10 s | `snapshot_request_id` | 5 attempts, then `unsaved` shown in the UI |
| Model call before the first byte | network error, 502/503/504 | 1 s, 2 s | fresh `request_id` and reservation from remaining funds only; retain prior maximum unless billing evidence permits release (§10.7) | 2 |
| Model call after streaming began | — | — | — | no retry; retain maximum pending final billing evidence, show the error |
| Model 429 | bounded wait only for proven unbilled responses (§10.7.4); then `model_busy` | `Retry-After` | — | gateway wait ≤ 60 s by default |
| MCP read tool | network error, 5xx | 0.5 s, 1 s | — | 2 |
| MCP mutating tool | by idempotency class (4.14) | — | operation key | — |
| Oban workers in the hub | transient exception or DB error; fenced workers stop | configured exponential backoff, capped 10 min | domain keys, state CAS and epochs | per worker, default 10; terminal failures alert |
| Delegated call | never retried by the caller automatically | — | `call_id` | `target_busy` ends the call |
| Background start deferred by `idp_unavailable` | Idp timeout or error | 1, 2, 4 … minutes | `opk_` stored on the unique occurrence row `(schedule_id, planned_instant)` before dispatch and reused for every retry and deferral ([§5.8](05-identity-and-security.md#58-offline-grants-and-schedules)) | until `background.idpDeferMax` (default 6 h), then the run is skipped and the owner notified |

Clients must stop retrying when the error's `retry` is `never` or `reconcile`, regardless of this
table.

## 4.16 Failure modes

| Failure | Detection | Behaviour | Data at risk |
|---|---|---|---|
| Hub leader loses its database session | keepalive failure | fenced in ≤ 2 s; standby takes over (4.11.5) | none; in-flight turns become `lost`, attempts `interrupted`, and recover only after safe reconciliation |
| Network partition between leader and database, leader process alive | keepalive failure | same as above; old leader's mutations fail the epoch check | none |
| Long GC pause or VM freeze of the leader | other side: lock released after keepalive timeout; leader on resume: keepalive fails | leader fences on resume before any dispatch; pending writes fail the epoch check | none |
| Pooler restarts | pooled queries fail | transactions retried by callers; leadership unaffected (direct session) | none |
| Listener session drops | Postgrex reconnect | catch-up scan by sequence | delay ≤ 30 s |
| Pod dies during a mutating tool call | heartbeat stops; operation in `dispatched` | turn `lost`, attempt `interrupted`; operation → `unknown` → reconciliation; at most one recovery turn only after every effect is known; an unknown effect waits for reconciliation or a human; never blind replay | possible external effect, made visible by reconciliation |
| Gateway crashes after sending a request upstream | operation stays `dispatched` past its timeout | reconciler moves it to `unknown` | as above |
| Event upload breaks | runtime retry | resume from `acked_seq` | none |
| Turn token expires during a long tool call | heartbeat failure | the call completes; the result is reported with a refreshed token or the turn is recovered | none |
| Old pod continues after `session_superseded` | stale `sep` | all its calls rejected; it exits | none |
| Clock skew between pod and hub | — | the hub never trusts pod time for decisions; token expiry is checked with ±30 s leeway at gateways | none |

## 4.17 Acceptance

1. With `database.url` pointing at a transaction-mode pooler and no `database.directUrl`, the
   installer refuses to install and names the missing setting.
2. Killing the leader's leadership connection (server-side `pg_terminate_backend`) causes the leader
   to return `hub_not_leader` on `turns:next` within 2 s; the standby dispatches a new turn within
   30 s; no turn is dispatched by two replicas (verified by the audit of `dispatched` events per epoch).
3. Freezing the leader process for 30 s (SIGSTOP) and resuming it: the resumed replica performs no
   dispatch and no committed mutation; every write it attempts fails with `stale_epoch`.
4. Dropping all `NOTIFY` messages for 5 minutes delays but loses no mailbox entry, approval answer or
   job event.
5. A turn token minted before a failover is rejected by `mutations:authorize` with `stale_epoch` while
   ordinary reads remain subject to independent online checks (§9.9), never token expiry alone.
6. Changing one argument of a mutating call after approval yields `approval_stale`; the gateway does
   not call the upstream.
7. Lose the response after a keyed effect under `once`: one send until fresh approval, then two
   sends total with one key and one effect. Fail over before claim: zero sends until fresh approval,
   then one. Fail over after claim: reconcile as unknown. Repeat with `natural`, live and revoked
   session/managed grants, stale cards and changed arguments; no unauthorized send or duplicate
   effect. Count network attempts separately from effects (AT-B06, AT-B14).
8. A `reconcilable` call (Mattermost post) whose response is lost is never re-sent; the probe finds
   the post by its operation key and marks the operation `succeeded`; exactly one post exists.
9. A `none` call whose response is lost produces a reconciliation card; nothing is repeated until a
   human answers.
10. A recovery turn after pod loss is created only after reconciliation; if an operation remains
    `unknown` or `needs_human`, no recovery turn is created and the conversation stays interrupted.
    A confirmed action is never repeated (checked on a scripted Engine session).
11. Event upload interrupted at a random point resumes without duplicate or missing events in the
    message record.
12. A runtime speaking only protocol minors outside the hub's window is refused with
    `protocol_unsupported`, and the rollout screen shows the pin as out of support.
13. Every error code in 4.9 is produced by at least one automated negative test.
14. The ADR-0018 slice and the queue checks report zero lost and zero duplicated external actions over
    the failover, database-break-during-submit and re-subscription scenarios.
15. The Engine yields by durably checkpointing its pre-result transcript and ending the
    isolated invocation; a mixed or parallel batch is rejected. The next invocation consumes the
    typed continuation marker and matched tool result, and a re-proposal under a fresh model
    call id does not execute.
16. The runtime cannot present an approval or execute an approved call; the MCP gateway executes it
    once per authorized attempt, and a resumed turn receives only the recorded result.
17. Every main, retry, compression-helper and child model request carries the selected `mdl` and
    reaches only the gateway; an independent fallback or auxiliary route is rejected and a
    mismatched actual route fails the turn.
18. Freeze the dispatcher before claim and after claim, including after its final check. Revoke,
    fail over and thaw. Count zero pre-claim sends, at most one accepted send, no second permit,
    and zero stale effects at a strict receiver. A lost claim ACK or expired send window leaves
    no permission to resend. Reject strict mode against an unfenced receiver.
19. On PostgreSQL 16 freeze a pooled client just after `FOR SHARE` with TCP open; separately run
    short statements continuously past 4 s. Verify backend termination, lock release within 5 s,
    no stale commit and new dispatch within 30 s. Repeat direct and after failover; disable the
    watchdog and verify writes stop, not that a fence disappears.
20. Duplicate POST, lose DELETE and its ACK separately, start another turn and restart the Hub.
    Assert one launch, unchanged deadline, busy on count/registry disagreement, repeated DELETE
    returns `204`, and no resurrection. Try a foreign pod, stale epoch and altered binding; reject
    each. With cleanup disconnected, enforce the original deadline and verify termination.

## 4.18 Decision records

- [ADR-0026: Hub leadership, sessions and epoch-checked mutations](../adr/0026-hub-leadership-sessions-epoch.md) — created by this chapter, closes B06.
- [ADR-0001: Control plane and runtime boundary](../adr/0001-control-plane-and-runtime-boundary.md) — planes, pods dial out.
- [ADR-0013: Control and compute planes](../adr/0013-control-and-compute-planes.md) — compute plane boundary.
- [ADR-0014: Kumoren Engine](../adr/0014-agent-runtime-hermes-python.md) — runtime behind the Runtime API.
- [ADR-0018: Gleam hub](../adr/0018-hub-and-ui-elixir-liveview.md) — accepted; the slice verifies Oban under leadership and SSE reconnect without re-sending approvals. Its original UI choice is superseded by [ADR-0036](../adr/0036-web-ui-vue-nuxt-pinia.md): the web UI is the `kumoren-ui` SPA ([chapter 17](17-web-ui.md)).
- [ADR-0019: Review items and v1 guards](../adr/0019-review-items-and-v1-guards.md) — turn timeout, reaper, 429 shaping.
- [ADR-0022: Background start check and revocation](../adr/0022-background-start-check-and-revocation.md) — `principal_revoked`, `idp_unavailable`.
- [ADR-0027: Job/checkpoint join, hub and Oban in one database](../adr/0027-job-checkpoint-join-one-database.md) — `pending_job` join (B07).
- [ADR-0034: Approval card and scopes](../adr/0034-approval-card-and-scopes.md) — approval binding used by 4.12.
