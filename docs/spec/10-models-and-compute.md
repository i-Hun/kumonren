# 10. Models and compute

Wire forms: [chapter 4](04-planes-and-contracts.md).

## 10.1 Building blocks and provenance

See [§3.2](03-components.md#32-full-provenance-table).

## 10.2 Model endpoint registry

- Endpoint: OpenAI-compatible `base_url`, `api: openai_chat` (`POST {base_url}/chat/completions`), registered by platform admin; none shipped; zero endpoints valid.
- Endpoint fields: `endpoint_id` (`mep_…`), unique `name`, `auth` (`{type: bearer|header|none, secret_ref}`; value only in gateway secret), `locality` (`internal|external`), `allowed_teams` (list or `*`), `limits` (`max_concurrency`, `requests_per_minute`, `timeout_first_byte_s` 30, `timeout_total_s` 600), `ca: bundle`, `state` (`enabled|disabled|retired`; only `enabled` routes).
- Company profile: `https` only; `http` needs cluster-internal name and `allow_plaintext: true` (postflight warning). TLS verification cannot be disabled.
- Model fields: `model_id` (`mdl_…` = token claim `mdl`), `upstream_name`, `display_name`, `context_window`, `max_output_tokens` (clamps `max_tokens`), `tokenizer` (optional verified `{id, version}`; absent/stale → maximum or refusal, never final billing evidence), versioned `prices`, probe-only `capabilities` (`chat`, `streaming`, `stream_usage`, `tool_calling`, `parallel_tool_calls`, `json_mode`), `usable_for` ⊆ `conversations|platform_functions|evals`, `health`, `state`. No `tool_calling` → no `conversations`.
- Registry changes = versioned rows; usage cites model and price version at reservation.
- Admin API (`Authorizer` action):

|Method and path|Action|Purpose|
|---|---|---|
|`GET /api/v1/admin/model-endpoints`|`model.endpoint.read`|endpoints, models, capabilities, health|
|`POST /api/v1/admin/model-endpoints`|`model.endpoint.manage`|register (`Idempotency-Key`); probe starts|
|`PATCH /api/v1/admin/model-endpoints/{endpoint_id}`|`model.endpoint.manage`|limits, teams, state; `If-Match`|
|`POST /api/v1/admin/model-endpoints/{endpoint_id}:probe`|`model.endpoint.manage`|probe now|
|`PUT /api/v1/admin/model-endpoints/{endpoint_id}/models/{model_id}/prices`|`model.price.manage`|new price version, `effective_from`|
|`POST /api/v1/admin/model-endpoints/{endpoint_id}:retire`|`model.endpoint.manage`|stop routing; users notified|

## 10.3 Capability probes

- P1 chat (`max_tokens: 8`): `200`, one choice, non-empty content, `usage`. P2 (`stream: true`, `stream_options.include_usage: true`): SSE chunks, `[DONE]`; `stream_usage` if usage chunk arrives. P3 `kumoren_probe_echo(value: string)`, `tool_choice: required`: schema-valid JSON arguments. P4 round trip echoes value; `tool_calling` needs P3+P4. P5: two tool calls in one message. P6 `response_format: {type: json_object}`: content parses. Billed to `platform`.
- Capability probes (versioned): at registration, daily at `models.probeTime`, on `:probe`, on change of `system_fingerprint` or upstream `model`. Health P1 every 60 s per enabled model, low priority within endpoint limits, never ahead of users; skips, local limits, 429 count neither way; one slot saturated 15 min gives no false `failing`.
- Health: `unknown` not selectable; `healthy` ≤ 5 % errors over 5 min; `degraded` above, or p95 first token > `models.degradedLatencyS` (10 s): selectable with warning; `failing` after 3 consecutive failed probes or 100 % errors for 1 min: selectable with will-fail warning; recovery after 2 passes and ≤ 5 %. Health never reroutes.
- Lost `tool_calling`: `conversations` removed, notice, next turn `422 unsupported_capability`; no other model chosen.

## 10.4 Model choice and switch — no default model

- No default model, no silent fallback. Until chosen: `409 model_not_selected`, nothing sent.
- Selectable = `state: enabled` with `conversations` in `usable_for` ∩ team policy (`allowed_models`, `locality`) ∩ agent profile ∩ caller rights, else `403 model_not_allowed`.
- Gateway routes only to `mdl`, never rewrites; off-claim route fails, audited. Route covers main, retries, compression helpers, children ([§6.7.2](06-hermes-lifecycle.md#672-continuation-turn)).
- Switch (`PUT /api/v1/conversations/{id}/model`) applies next turn; capability losses need `confirm` (e.g. `confirm: ["no_streaming"]`), else `412 precondition_failed`; revalidates context, tools, source rights without resetting spend, rewriting audit or replaying checkpoints.
- Fallback: off by default; one named selectable model per conversation, at its price; team policy may forbid. Hub-only, before output or tool dispatch, after definitive primary failure and settlement: recheck policy and budget, fence old token, new token (`mdl` = fallback) and request ID; once.
- Background work, model unavailable: `skipped` (`model_unavailable`), owner notified. Platform functions use `platform.models.<function>`; unset → off, admin screen says so.
- Disabled/retired model: `model_state: unavailable`, banner, `409 model_unavailable`; running turn finishes current request, next refused.
- Responses carry `x-kumoren-request-id`, `x-kumoren-model-actual`, `x-kumoren-route` (`gateway → <endpoint name> / <upstream name>`), if used `x-kumoren-fallback`; audit keeps route for audit retention (default 400 days).
- User API: `GET /api/v1/models?conversation_id={id}` (capabilities, health, prices, disabled reasons); `GET /api/v1/model-endpoints` (no URLs/keys); `PUT /api/v1/conversations/{id}/model` (`model_id`, `confirm`, optional `fallback_model_id`, operation key); `GET /api/v1/turns/{turn_id}` (requested and actual model, route, fallback, latency, cost).
- Screen `04-model-select` empty state: "No model selected — choose one to start."

## 10.5 Prices

- Per million input, output, cached tokens (`input_per_m`, `output_per_m`, `cache_read_per_m` default `input_per_m`); per vCPU-, GiB-, GPU-hour; artifact GiB-month.
- One `billing.currency` (`USD`); versioned by `effective_from`; priced at reservation; settled rows immutable. Probes and platform functions charge the `platform` account (own limit).

## 10.6 Budgets, quotas and fuses

- Person (`person.limit`) and team limits per calendar month (`billing.period`) → `quota_exhausted` at reservation; running turns keep their hold. Team soft limit: alert, banner; hard: new turns and jobs refused.
- Fuses: `turn.maxTokens`, `turn.maxCost`, chain `max_cost` ([§7.4.4](07-team-agents-and-tasks.md#744-what-a-hop-inherits)), job `limits.budget` (`budget_exceeded`). Pool: concurrent quota → job stays `queued`; period quota → refused.
- `PUT /api/v1/teams/{team_id}/budget`: team admin up to platform ceiling, above needs platform admin; limit changes audited.
- Job and model holds share one root-payer balance. Artifact storage exhausted → new collection and publish fail; retained artifacts stay readable, never deleted to make room.

## 10.7 Reservation and settlement

- Reserve before, settle after, per unique `request_id`; unreservable requests not sent.
- Hard limits need a verified upper bound; unbounded routes refused. Route and tariff bound at reservation; rerouting needs fresh reservation.

### 10.7.1 Records

- One quota ledger, no side ledger:

|Record|Key|Contents|
|---|---|---|
|`budget_counters`|`(account, period)`|`limit`, `reserved`, `settled`; per person, team, platform; `SELECT … FOR UPDATE`|
|`holds`|`hold_id`|`root_id`, `parent_id`, owner (`turn_id`, `call_id`, `job_id` or `reserve`), payers, `amount`, `drawn`, `state`|
|`reservations`|`request_id` unique|`hold_id`, model and price version, period, maximum cost, `max_tokens`, `state`, `expires_at`|
|`usage`|`request_id` unique|evidence, provisional flag, tokens, cost, `model_requested`, `model_actual`, route, status, chain ids, payer|
- Every reservation is a hold, incl. owner `reserve` (`purpose: verification`, `binding` = verifier digest/principal); no reserve without verifier ([ADR-0039](../adr/0039-verification-reserve.md)).
- Lock order: platform, team, person, then holds root first.
- Payers: human root → billing team and person; team schedule or eval → team; service trigger → sponsoring team; probes → platform. Children inherit root; no rebilling. Never infer a person from an administrator contact. Run now needs separate permission to exercise the pinned grant.

### 10.7.2 Holds

- One root per execution; `settled + reserved ≤ limit` on every account; limit cut below exposure rejected.
- Root turns reserve `min(turn.maxCost, balance)`, balance = least available account balance; below `models.minRequestTokens` (2,000) defer ≤ 60 s, then `quota_exhausted`.
- Job submit earmarks whole `limits.budget` from the enclosing allocation (direct scheduled job: own root). Short → extend that root only by the shortfall within headroom and enclosing caps, else refuse before dispatch. Never enlarge a delegated slice or turn fuse.
- Continuations inherit allocations and caps; never reset chain spend or reclaim job exposure. Release on rejection needs proof of non-dispatch.
- Lease earmark = Σ units × price/quantum × ceil((max lifetime incl. startup + stop delay)/quantum) + fees; no enforceable ceiling → reject under hard cap. Paid + outstanding model maxima + compute exposure + proposed ≤ job slice; no release on eviction, cancel, turn exit.
- Verification reserve excluded from others' free funds; only binding-matching slices draw it; others blocked only by it → `verification_reserve`, exhausted verifier → `quota_exhausted`. Survives failed attempts and pauses until root close or audited release.

### 10.7.3 Request path

- Verify token, assign `req_<uuidv7>`, reserve after live authorization ([§5.4.4](05-identity-and-security.md#544-authority-lifetimes)); hub may return smaller `max_tokens`: clamp, revalidate before every send, settle with evidence. Never infer billing from bytes delivered.

### 10.7.4 Settlement by outcome

- Unknown billing consumes the maximum; zero needs proof of no billing. Stop, timeouts, hold closure, rollover never release an unresolved amount.
- Proven unbilled `429`: wait per `Retry-After` up to `models.busyMaxWaitS` (60 s), `model_busy` notice; at limit or unproven: `rejected_busy`, maximum unless proven.
- `failed_before_output` (502/503/504, connect error): maximum unless proven unbilled or final charge known; retry per [§4.15](04-planes-and-contracts.md#415-retry-rules).
- `stream_broken`, `client_aborted`, `fuse_hit`, `expired` (timeout + 5 min), no `stream_usage`: maximum pending final evidence; no automatic resend. Fuse before reserve: `quota_exhausted`, `details.scope: turn_fuse`.
- Nested rows carry `chain_id`, `call_id`, `parent_call_id`, `depth`, root payer; job calls draw from job slice, carry `job_id`. Every billable retry: new `request_id`.
- One usage row per `request_id`, forward-only CAS; one idempotency key per evidence revision; deltas at original price and period; unused funds → open hold or surviving parent, never reopen a hold; conflicting evidence quarantined.

### 10.7.5 Consistency checks

- Hourly reconciliation of `usage` + lease charges vs `budget_counters.settled`; drift alerts `KumorenUsageCounterDrift`, rebuild under lock; usage delayed > 5 min flagged.

## 10.8 Model gateway

- Gleam policy proxy (sole ingress) → isolated MIT-core LiteLLM transport holding provider keys.

### 10.8.1 Mandatory in the company profile (B10)

- `profile: company` (Kubernetes default) rejects `modelGateway.enabled: false`; only the transport is replaceable (`modelGateway.external`: allowlisted in-zone service, mutual auth, no arbitrary URLs/redirects, conformance suite in postflight; missing evidence blocks admission).
- No bypass: failures → `503`; runtime's only model setting is the gateway URL. Only the transport reaches endpoints ([§11.3](11-company-infrastructure.md#113-ports-and-permissions-matrix)). Single-node: gateway as Compose service, same proxy.

### 10.8.2 The policy proxy

- Transport retries, routing, fallback off; `LITELLM_OFFLINE_MODE=true`; transport master key hidden from pods; `litellm-enterprise` or `enterprise/` files fail the build; no spend database.

### 10.8.3 Gateway failure modes

- Reserve unreachable (2 s): `503`. Settle unreachable: buffer, retry by `request_id`; sweeper charges `expired`. Slow endpoint: `upstream_timeout`. Revoked principal: denied, delivery stopped, settlement kept.

## 10.9 Screen `18-quotas`

- Reserved, settled, limits per person, team, pool, model; members see own row.
- API (every `PUT` carries an operation key): `GET /api/v1/teams/{team_id}/usage?period=&group_by=person|model`, CSV `GET /api/v1/teams/{team_id}/usage?period=…&format=csv`, `GET /api/v1/me/usage?period=…`, `PUT /api/v1/teams/{team_id}/members/{person_id}/limit`, `PUT …/budget` (§10.6), `PUT …/compute-quota` (§10.16).

## 10.10 Compute plane: queue and executors

- Job when GPU, beyond `terminal` limits or over two minutes.
- Oban `compute_admit`, `compute_dispatch`; `hub.jobs` holds domain state, not a second queue. Admission: policy (registry, grants, egress, cost tags, per-job maxima), budget slice, team quota **and** pool capacity; fair share by lowest allocation/weight (`compute.teamWeights`, equal), then priority, then oldest; no preemption. Queue position recomputed every 5 s and at every job end.
- `kubernetes`: Job `kj-<job_id>-<attempt>`, `backoffLimit: 0`, `restartPolicy: Never`, non-root, read-only root, capabilities dropped, seccomp `RuntimeDefault`, `runtimeClassName` from values, `automountServiceAccountToken: false`, default-deny egress via proxy; verify attempt (§10.14.1) even on `AlreadyExists`. `local`: rootless Podman, cgroup limits, GPUs via CDI, same rules.

## 10.11 Job spec `kumoren.dev/job/v1`

- Strict schema; required: exact `apiVersion`, `name` (≤ 63), `image`, `command`, `resources`, `limits.budget`, `idempotency_key` (`opk_…`).
- Tags pinned to digests; secret in `env` → `invalid_request` (`details.field: env.X`); `limits.retries` 0–3, infrastructure only.
- `inputs.workspace`: committed `job_input`; `inputs.git` `{repo, commit}`: full commit hash; `resources` `{cpu, memory, gpu: {count, class}, disk}` within pool maxima; `limits.queueTimeout` (§10.12); `grants`: names only (e.g. `hub:object/team-data/2026/q3.csv:read`, `model-gateway`, `mcp:tickets.read`); `inputs.datasets`: exact keys, never prefixes; `egress` ⊆ agent profile job list; `priority: high` needs `compute.priority.high`; pool policy sets required `cost_tags`; `wait: inline` only if `limits.deadline` ≤ 60 s.
- Request hash: canonical spec without `idempotency_key`, before tag resolution.

### 10.11.1 Source secrets versus job tokens

- No source secrets in `env`, inputs, image.
- Per attempt: model token on job sublimit, MCP token for named tools, no S3 credential ([§11.8](11-company-infrastructure.md#118-object-storage)); files under `/var/run/kumoren/grants/`, revoked at job end, never in spec, logs, artifacts.
- Reads via hub gate as `job:<job_id>`, bound to job, principal, purpose, object version; ACLs rechecked even for existing handles; audited as acting for the agent's principal.

## 10.12 Job lifecycle and timeouts

|State|Next|
|---|---|
|`submitted`|`queued`, `rejected`, `cancelling`|
|`queued`|`starting`, `cancelling`|
|`starting`|`running`; `retrying` (retries left, safe restart); `failed` only after confirmed termination; `cancelling`|
|`running`|`succeeded`, `failed`, `deadline_exceeded`, `budget_exceeded`, `cancelling`, `retrying`|
|`retrying`|`starting`, `cancelling`|
|`cancelling`|confirmed stop or real finish (§10.14.5)|

Terminal: `rejected`, `succeeded`, `failed`, `deadline_exceeded`, `budget_exceeded`, `expired_in_queue`, `cancelled`.

Timers, default (bound):

- inline wait (requested job duration from submit) 60 s → `pending_job` checkpoint;
- queue 6 h (7 d) → fence, stop, `expired_in_queue`;
- start 10 min (30 min) → `retrying` (`start_timeout`) only after verified safe stop, else `failed`;
- deadline 1 h (`compute.maxDeadline`) → SIGTERM, 30 s grace, SIGKILL; starts at first dispatch intent, never resets;
- cancel grace 30 s (120 s) → SIGKILL; checkpoint deadline = queue + deadline + 10 min;
- turn timeout 15 min, suspended only by inline wait; log chunks every 5 s or 256 KiB; resync 60 s over `kj-*` objects.

Retries count executor restarts only, after fencing, token revocation, proof of no duplicate effect.

## 10.13 Artifacts and logs

- `jobs/<job_id>/`: `logs/<attempt>/<seq>.log.zst` (`compute.logRetention`, 30 d), `artifacts/sha256/<digest>` (`compute.artifactRetention`, 90 d, longer while referenced), `result.json` (`job_id`, attempt, exit code, outcome, usage, cost, artifacts `{path, digest, size, media_type}`, metrics from `/var/run/kumoren/metrics.json`); over `compute.maxArtifactBytes` (5 GiB) or pool quota → `payload_too_large`, outcome unchanged, missing outputs listed.
- Uploads via exact-object hub handles; out-of-path symlinks skipped and reported.
- Secret hits quarantine artifacts (owner only, never to model); stdout/stderr scanned across chunks, redacted before storage or SSE.
- Agent gets `result.json`, log tail ≤ 200 lines/16 KB, `artifact://<team>/<job_id>/<path>`; never the full log in its prompt. Jobs never write into a live workspace.
- Receipts: declared artifacts, never interpreted by the Hub; missing ones never pass; env values hashed; check-definition digest ≠ pinned plan disqualifies.

## 10.14 Job ↔ checkpoint join (B07)

- One resume per live checkpoint; Stop fences first.

### 10.14.1 Invariants

- Origin XOR: `turn_step(turn_id, step_seq, tool_call_id)` or `schedule_occurrence(occurrence_id UNIQUE)`; direct jobs get a fresh Hub `opk`, no checkpoint.
- `(subject, operation_key)` unique; mismatch `409 operation_key_conflict`.
- Job, operation, Oban dispatch commit in one `Repo.transaction` owned by the bridge ([§18.3.2](18-repositories.md#1832-kumoren-hub--control-plane), [ADR-0027](../adr/0027-job-checkpoint-join-one-database.md)).
- One outcome per job (`job_outcomes`, key `job_id`); later writes = `late_event`. Continuations: unique `checkpoint_id` and `job_id`. Both halves lock job row before checkpoint, after account locks; epoch-checked ([§4.12](04-planes-and-contracts.md#412-epoch-checked-mutations)).
- Oban arguments via a Gleam decoder returning `Result`; reload and recheck. Dedup never authorizes another effect.
- Persist `(job_id, attempt, spec_digest, input_generation, dispatch_nonce)` before I/O; one-use start claim; bind UID by CAS.

### 10.14.2 Submit with a checkpoint (default, `wait: checkpoint`)

- One transaction: check epoch, `Authorizer`, budget; insert operation, job, allocation, `pending_job` checkpoint, `compute_admit`; return `201`; turn ends `status: paused`.

### 10.14.3 Inline wait converted to a checkpoint

- `wait: inline` polls ≤ 60 s; terminal poll selects `inline_selected`, later checkpoint requests get `200 inline_result`. On expiry runtime requests a checkpoint; whichever half commits second creates exactly one continuation. Turn ending without checkpoint cancels the job (`turn_ended`).
- Outcome first: checkpoint returns `201` `state: resolved`. Selection ≠ delivery. Engine commits once by `(turn_id, step_seq, tool_call_id, job_id)`. Never resubmit; recovery reads operations list. `checkpoint_conflict` needs a different actual checkpoint.

### 10.14.4 Finish

- Terminal evidence records one outcome, settles, resolves an eligible checkpoint atomically. Past deadline: checkpoint `expired`, stop requested; later outcomes → job history only.

### 10.14.5 Cancel versus finish

- `POST /api/v1/jobs/{job_id}:cancel` sets `cancel_requested_at` and `cancelling`; first confirmed terminal write wins; already terminal → `409`. Job cancel resumes an eligible checkpoint once; revocation never resumes.
- Finished before stop: real outcome, `cancel_requested: true`. Queued job that may have started stays `cancelling` until confirmed stop; hold and exposure stay.

### 10.14.6 Sweeper

- `compute_join_sweeper` (leader, epoch-checked) every 60 s: repairs unpaired halves, alerts `KumorenComputeOrphan`, retries continuations undelivered for 10 min.
- Orphans: resume admission only if never dispatched; no deletion by name; `inline_selected` never becomes a continuation; never invent a checkpoint.

### 10.14.7 Crash points

- Every crash or lost ACK → one job, one outcome, one continuation; duplicate consumption → `already_resumed`. Retries reuse `checkpoint_id` and `opk`; reaper treats checkpointed turn as `paused`, not `lost`.

### 10.14.8 Tests

- Lost ACK, pod kill, duplicate finish, inline race (1,000 runs), cancel race (1,000 runs), failover, key conflict, deadline, workload swap, delayed delivery after Stop; on real PostgreSQL and kind; zero lost or duplicated continuations.

## 10.15 Screen `11-job`

- State, queue position, cost, log tail; non-owners `403`.

## 10.16 API summary

- `job.read`: `GET /api/v1/jobs?agent_id=&state=`, `GET /api/v1/jobs/{job_id}`, `GET /api/v1/jobs/{job_id}/artifacts` (handles 5 min). `job.logs`: `GET /api/v1/jobs/{job_id}/logs?after={seq}`. `job.cancel`: `POST …:cancel` (operation key). Live: UI socket topic `job:{id}` ([§17.5](17-web-ui.md#175-event-stream)).
- `GET /api/v1/teams/{team_id}/compute` (`quota.read`), `PUT /api/v1/teams/{team_id}/compute-quota` (`quota.manage`, within platform ceiling). MCP: `job.submit|status|logs|cancel`.
- Errors: [§4.9](04-planes-and-contracts.md#49-error-catalogue); `verification_reserve` is `429`.

## 10.17 Failure modes

- Endpoint down: `upstream_error`, nothing reroutes. Gateway down: no model calls, no bypass. Object store down at collect: retried 30 min, then missing outputs listed.

## 10.18 Acceptance

1. New conversation posting a message → `model_not_selected`; gateway access log empty for it.
2. No value, migration or seed creates a default model (grep values and seeds).
3. `model` ≠ token's `mdl` → `model_not_allowed`.
4. Model without tool calling: incompatible, unselectable; nothing chosen silently.
5. Mid-turn switch: running turn stays on old model, next turn uses new; switch audited.
6. At team hard limit: new turn `quota_exhausted`, running turn completes within its hold; settled + reserved never exceeds limit (1 h, 100 concurrent agents).
7. Proven unbilled `429` for 30 s: one `model_busy` notice, one settlement, no duplicate charge; beyond default wait: `model_busy`, settled 0.
8. Stream cut after 500 output tokens, and Stop during generation, never reduce the charge without final evidence; no resend.
9. Gateway killed mid-stream: sweeper settles `expired` at reserved amount; verified late receipt replaces it.
10. Chain A→B→C settles to root payer with `chain_id`, `depth`, never above `max_cost`.
11. Agent and job pods cannot open TCP to a model endpoint (postflight).
12. Gateway image has no LiteLLM `enterprise/` file.
13. All §10.14.8 tests pass: zero lost, zero duplicated continuations.
14. Secret in `env` refused; job tokens never in logs, `result.json`, artifacts (100 jobs).
15. Every usage row has `request_id`, `model_requested`, `model_actual`, route, payer, status.
16. Job holds no bucket credential; handles serve one key and method, cannot list, delete, read another key; protected read outside hub gate as `job:<job_id>` refused.
17. Sidecar upload outside declared output paths refused and reported; each output and log chunk uses its own exact-object PUT handle.
18. One-request budget, `504` before bytes, then retry and fallback: one upstream request. Ambiguous `429`, lost settlement, hold closure, expiry raced with a lower receipt duplicated after rollover: one adjustment in original period, none in new. Proven non-dispatch releases all; unbounded tariff rejected before I/O.
19. Root with planned verifier keeps its reserve: slice blocked only by it, or tagged `purpose: verification` with non-matching digest or principal → `verification_reserve`; verifier still fits; exhausted verifier → `quota_exhausted`; no verifier, no reserve line.
20. Reserve survives failed verifier attempt and pause; only root close or audited owner release returns it; replay returns same lines; preview opens no hold.
21. Receipt whose check-definition digest ≠ pinned plan does not qualify; definitions and plan never read from candidate checkout; missing, cancelled, lost-attempt receipts not a pass; env values only hashed; receipts returned via artifact ACLs uninterpreted.

## 10.19 Decision records

- [ADR-0027](../adr/0027-job-checkpoint-join-one-database.md), [ADR-0030](../adr/0030-model-endpoints-gateway-no-default.md), [ADR-0039](../adr/0039-verification-reserve.md).
