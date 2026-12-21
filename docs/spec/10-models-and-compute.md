# 10. Models and compute

Models, budgets and the mandatory gateway (B10); jobs and the job ↔ checkpoint join (B07). Wire
forms: [chapter 4](04-planes-and-contracts.md).

## 10.1 Building blocks and provenance

See [§3.2](03-components.md#32-full-provenance-table).

## 10.2 Model endpoint registry

- Endpoint: OpenAI-compatible `base_url`, `api: openai_chat` (`POST {base_url}/chat/completions`), registered by a platform admin; none shipped; zero endpoints is valid.
- Endpoint fields: `endpoint_id` (`mep_…`), unique `name`, `auth` (`{type: bearer|header|none, secret_ref}`; value only in the gateway secret), `locality` (`internal|external`), `allowed_teams` (list or `*`), `limits` (`max_concurrency`, `requests_per_minute`, `timeout_first_byte_s` 30, `timeout_total_s` 600), `ca: bundle`, `state` (`enabled|disabled|retired`; only `enabled` routes).
- Company profile: `https` only; `http` needs a cluster-internal name and `allow_plaintext: true` (postflight warning). TLS verification cannot be disabled.
- Model fields: `model_id` (`mdl_…` = token claim `mdl`), `upstream_name`, `display_name`, `context_window`, `max_output_tokens` (clamps `max_tokens`), `tokenizer` (optional verified `{id, version}`; absent or stale → maximum or refusal, never final billing evidence), versioned `prices`, probe-only `capabilities` (`chat`, `streaming`, `stream_usage`, `tool_calling`, `parallel_tool_calls`, `json_mode`), `usable_for` ⊆ `conversations|platform_functions|evals`, `health`, `state`. No `tool_calling` → no `conversations`.
- Registry changes are versioned rows; usage references the model and price version current at reservation.
- Admin API (`Authorizer` action); short forms `PATCH /{endpoint_id}`, `PUT …/models/{model_id}/prices`:

| Method and path | Action | Purpose |
|---|---|---|
| `GET /api/v1/admin/model-endpoints` | `model.endpoint.read` | endpoints, models, capabilities, health |
| `POST /api/v1/admin/model-endpoints` | `model.endpoint.manage` | register (`Idempotency-Key`); probe starts |
| `PATCH /api/v1/admin/model-endpoints/{endpoint_id}` | `model.endpoint.manage` | limits, teams, state; `If-Match` |
| `POST /api/v1/admin/model-endpoints/{endpoint_id}:probe` | `model.endpoint.manage` | probe now |
| `PUT /api/v1/admin/model-endpoints/{endpoint_id}/models/{model_id}/prices` | `model.price.manage` | new price version, `effective_from` |
| `POST /api/v1/admin/model-endpoints/{endpoint_id}:retire` | `model.endpoint.manage` | stop routing; users notified |

## 10.3 Capability probes

- P1 chat (`max_tokens: 8`): `200`, one choice, non-empty content, `usage`. P2 streaming (`stream: true`, `stream_options.include_usage: true`): SSE chunks and `[DONE]`; `stream_usage` if the usage chunk arrives. P3 `kumoren_probe_echo(value: string)`, `tool_choice: required`: schema-valid JSON arguments. P4 round trip echoes the value; `tool_calling` needs P3 and P4. P5: two tool calls in one message. P6 `response_format: {type: json_object}`: content parses. Billed to `platform`.
- Capability probes: at registration, daily at `models.probeTime`, on `:probe`, on change of `system_fingerprint` or upstream `model`; versioned. Health P1 every 60 s per enabled model at low priority within endpoint limits, never ahead of users; skips, local limits and 429 count neither way; one slot saturated 15 min gives no false `failing`.
- Health: `unknown` not selectable; `healthy` ≤ 5 % errors over 5 min; `degraded` above, or p95 first token > `models.degradedLatencyS` (10 s), selectable with warning; `failing` after 3 consecutive failed probes or 100 % errors for 1 min, selectable with a will-fail warning; recovery after 2 passes and ≤ 5 %. Health never reroutes.
- Lost `tool_calling`: `conversations` removed, notice, next turn `422 unsupported_capability`; no other model chosen.

## 10.4 Model choice and switch — no default model

- No default model, no silent fallback. Until chosen: `409 model_not_selected`, nothing sent.
- Selectable = `state: enabled` with `conversations` in `usable_for` ∩ team policy (`allowed_models`, `locality`) ∩ agent profile ∩ caller rights, else `403 model_not_allowed`.
- The gateway routes only to `mdl`, never rewrites; an off-claim route fails and is audited.
- Switch (`PUT /api/v1/conversations/{id}/model`) applies next turn; capability losses need `confirm` (e.g. `confirm: ["no_streaming"]`), else `412 precondition_failed`. It revalidates context, tools and source rights without resetting spend, rewriting audit or replaying checkpoints. The route covers retries, compression and children.
- Fallback: off by default; one named selectable model per conversation, charged at its price; team policy may forbid it. Hub-only, before output or tool dispatch, after definitive primary failure and settlement: recheck policy and budget, fence the old token, new token (`mdl` = fallback) and request ID; once.
- Background work with an unavailable model: `skipped` (`model_unavailable`), owner notified. Platform functions use `platform.models.<function>`; unset → off, admin screen says so.
- Disabled or retired model: `model_state: unavailable`, banner, `409 model_unavailable`; a running turn finishes its current request, the next is refused.
- Responses carry `x-kumoren-request-id`, `x-kumoren-model-actual`, `x-kumoren-route` (`gateway → <endpoint name> / <upstream name>`) and, if used, `x-kumoren-fallback`; the audit keeps the route for the audit retention (default 400 days).
- User API: `GET /api/v1/models?conversation_id={id}` (capabilities, health, prices, disabled reasons); `GET /api/v1/model-endpoints` (no URLs or keys); `PUT /api/v1/conversations/{id}/model` (`model_id`, `confirm`, optional `fallback_model_id`, operation key); `GET /api/v1/turns/{turn_id}` (requested and actual model, route, fallback, latency, cost).
- Screen `04-model-select`: empty state "No model selected — choose one to start."

## 10.5 Prices

- Per million input, output and cached tokens (`input_per_m`, `output_per_m`, `cache_read_per_m` defaulting to `input_per_m`); per vCPU-, GiB- and GPU-hour; artifact GiB-month.
- One `billing.currency` (`USD`); versioned by `effective_from`; priced at reservation; settled rows immutable. Probes and platform functions charge the `platform` account, which has its own limit.

## 10.6 Budgets, quotas and fuses

- Person (`person.limit`) and team limits per calendar month (`billing.period`) give `quota_exhausted` at reservation; running turns keep their hold. Team soft limit: alert and banner; hard: new turns and jobs refused.
- Fuses: `turn.maxTokens`, `turn.maxCost`, chain `max_cost` ([§7.4.4](07-team-agents-and-tasks.md#744-what-a-hop-inherits)), job `limits.budget` (`budget_exceeded`). Pool: concurrent quota → job stays `queued`; period quota → refused.
- `PUT /api/v1/teams/{team_id}/budget`: team admin up to the platform ceiling, above needs a platform admin; limit changes are audited.
- Job and model holds share one root-payer balance. Artifact storage exhaustion fails new collection and publish; retained artifacts stay readable, never deleted to make room.

## 10.7 Reservation and settlement

- Reserve before, settle after, per unique `request_id`; unreservable requests are not sent.
- Hard limits need a verified upper bound; unbounded routes are refused. Bind route and tariff at reservation; rerouting needs a fresh reservation.

### 10.7.1 Records

- One quota ledger, no side ledger:

| Record | Key | Contents |
|---|---|---|
| `budget_counters` | `(account, period)` | `limit`, `reserved`, `settled`; per person, team, platform; `SELECT … FOR UPDATE` |
| `holds` | `hold_id` | `root_id`, `parent_id`, owner (`turn_id`, `call_id`, `job_id` or `reserve`), payers, `amount`, `drawn`, `state` |
| `reservations` | `request_id` unique | `hold_id`, model and price version, period, maximum cost, `max_tokens`, `state`, `expires_at` |
| `usage` | `request_id` unique | evidence, provisional flag, tokens, cost, `model_requested`, `model_actual`, route, status, chain ids, payer |
- Every reservation is a hold, including owner `reserve` (`purpose: verification`, `binding` = verifier digest/principal); no reserve without a verifier ([ADR-0039](../adr/0039-verification-reserve.md)).
- Lock order: platform, team, person, then holds root first.
- Payers: human root → billing team and person; team schedule or eval → team; service trigger → sponsoring team; probes → platform. Children inherit the root; no rebilling. Never infer a person from an administrator contact. Run now needs separate permission to exercise the pinned grant.

### 10.7.2 Holds

- One root per execution; `settled + reserved ≤ limit` on every account; a limit cut below exposure is rejected.
- Root turns reserve `min(turn.maxCost, balance)`, balance = least available account balance; below `models.minRequestTokens` (2,000) defer ≤ 60 s, then `quota_exhausted`.
- Job submit earmarks the whole `limits.budget` from the enclosing allocation (direct scheduled job: own root). If short, extend that root only by the shortfall within headroom and enclosing caps, else refuse before dispatch. Never enlarge a delegated slice or a turn fuse.
- Continuations inherit allocations and caps; never reset chain spend or reclaim job exposure. Release on rejection needs proof of non-dispatch.
- Lease earmark = Σ units × price/quantum × ceil((maximum lifetime incl. startup + stop delay)/quantum) + fees; no enforceable ceiling → reject under hard cap. Paid + outstanding model maxima + compute exposure + proposed ≤ job slice; no release on eviction, cancel or turn exit.
- The verification reserve is excluded from others' free funds; only binding-matching slices draw it; others blocked only by it get `verification_reserve`, an exhausted verifier `quota_exhausted`. It survives failed attempts and pauses until root close or audited release.

### 10.7.3 Request path

- Verify token, assign `req_<uuidv7>`, reserve after live authorization ([§5.4.4](05-identity-and-security.md#544-authority-lifetimes)); the hub may return a smaller `max_tokens`; clamp, revalidate before every send, settle with evidence. Never infer billing from bytes delivered.

### 10.7.4 Settlement by outcome

- Unknown billing consumes the maximum; zero needs proof of no billing. Stop, timeouts, hold closure and rollover never release an unresolved amount.
- Proven unbilled `429` waits per `Retry-After` up to `models.busyMaxWaitS` (60 s) with a `model_busy` notice; at the limit or unproven: `rejected_busy`, maximum unless proven.
- `failed_before_output` (502/503/504, connect error): maximum unless proven unbilled or final charge known; retry per [§4.15](04-planes-and-contracts.md#415-retry-rules).
- `stream_broken`, `client_aborted`, `fuse_hit`, `expired` (timeout + 5 min), no `stream_usage`: maximum pending final evidence; no automatic resend. Fuse before reserve: `quota_exhausted`, `details.scope: turn_fuse`.
- Nested rows carry `chain_id`, `call_id`, `parent_call_id`, `depth`, root payer; job calls draw from the job slice and carry `job_id`. Every billable retry needs a new `request_id`.
- One usage row per `request_id`, forward-only CAS; one idempotency key per evidence revision; deltas at the original price and period; unused funds go to the open hold or surviving parent, never reopen a hold; conflicting evidence is quarantined.

### 10.7.5 Consistency checks

- Hourly reconciliation of `usage` plus lease charges against `budget_counters.settled`; drift alerts `KumorenUsageCounterDrift`, rebuild under lock; usage delayed over 5 min is flagged.

## 10.8 Model gateway

- Gleam policy proxy (sole ingress) before an isolated MIT-core LiteLLM transport holding provider keys.

### 10.8.1 Mandatory in the company profile (B10)

- With `profile: company` (Kubernetes default) `modelGateway.enabled: false` is rejected; only the transport is replaceable (`modelGateway.external`: allowlisted in-zone service, mutual auth, no arbitrary URLs or redirects, conformance suite in postflight; missing evidence blocks admission).
- No bypass: failures give `503`; the runtime's only model setting is the gateway URL. Only the transport reaches endpoints ([§11.3](11-company-infrastructure.md#113-ports-and-permissions-matrix)). Single-node keeps the gateway as a Compose service with the same proxy.

### 10.8.2 The policy proxy

- Transport retries, routing and fallback off; `LITELLM_OFFLINE_MODE=true`; transport master key hidden from pods; `litellm-enterprise` or `enterprise/` files fail the build; no spend database.

### 10.8.3 Gateway failure modes

- Reserve unreachable (2 s): `503`. Settle unreachable: buffer, retry by `request_id`; the sweeper charges `expired`. Slow endpoint: `upstream_timeout`. Revoked principal: denied, delivery stopped, settlement kept.

## 10.9 Screen `18-quotas`

- Reserved, settled and limits per person, team, pool and model; members see their own row.
- API: `GET /api/v1/teams/{team_id}/usage?period=&group_by=person|model` (`GET /api/v1/teams/{team_id}/usage?period=…&format=csv`), `GET /api/v1/me/usage?period=…`, `PUT …/members/{person_id}/limit` (`PUT /api/v1/teams/{team_id}/members/{person_id}/limit`), `PUT …/budget`, `PUT …/compute-quota`; every `PUT` carries an operation key.

## 10.10 Compute plane: queue and executors

- Job when GPU, beyond `terminal` limits or over two minutes.
- Oban `compute_admit` and `compute_dispatch`; `hub.jobs` holds domain state, not a second queue. Admission: policy (registry, grants, egress, cost tags, per-job maxima), budget slice, team quota **and** pool capacity; fair share by lowest allocation/weight (`compute.teamWeights`, equal), then priority, then oldest; no preemption. Queue position recomputed every 5 s and at every job end.
- `kubernetes`: Job `kj-<job_id>-<attempt>`, `backoffLimit: 0`, `restartPolicy: Never`, non-root, read-only root, capabilities dropped, seccomp `RuntimeDefault`, `runtimeClassName` from values, `automountServiceAccountToken: false`, default-deny egress via the proxy; verify the attempt (§10.14.1) even on `AlreadyExists`. `local`: rootless Podman, cgroup limits, GPUs via CDI, same rules.

## 10.11 Job spec `kumoren.dev/job/v1`

- Strict schema; required exact `apiVersion`, `name` (≤ 63), `image`, `command`, `resources`, `limits.budget`, `idempotency_key` (`opk_…`).
- Tags pinned to digests; secret in `env` → `invalid_request` (`details.field: env.X`); `limits.retries` 0–3, infrastructure only.
- `inputs.workspace`: committed `job_input`; `inputs.git` `{repo, commit}`: full commit hash; `resources` `{cpu, memory, gpu: {count, class}, disk}` within pool maxima; `limits.queueTimeout` (§10.12); `grants`: names only (e.g. `hub:object/team-data/2026/q3.csv:read`, `model-gateway`, `mcp:tickets.read`); `inputs.datasets`: exact keys, never prefixes; `egress` ⊆ agent profile job list; `priority: high` needs `compute.priority.high`; pool policy sets required `cost_tags`; `wait: inline` only if `limits.deadline` ≤ 60 s.
- Request hash: canonical spec without `idempotency_key`, before tag resolution.

### 10.11.1 Source secrets versus job tokens

- No source secrets in `env`, inputs or image.
- Per attempt: model token on the job sublimit, MCP token for named tools, no S3 credential ([§11.8](11-company-infrastructure.md#118-object-storage)); files under `/var/run/kumoren/grants/`, revoked at job end, never in spec, logs or artifacts.
- Reads go through the hub gate as `job:<job_id>`, bound to job, principal, purpose and object version; ACLs rechecked even for existing handles; audited as acting for the agent's principal.

## 10.12 Job lifecycle and timeouts

| State | Next |
|---|---|
| `submitted` | `queued`, `rejected`, `cancelling` |
| `queued` | `starting`, `cancelling` |
| `starting` | `running`; `retrying` (retries left, safe restart); `failed` only after confirmed termination; `cancelling` |
| `running` | `succeeded`, `failed`, `deadline_exceeded`, `budget_exceeded`, `cancelling`, `retrying` |
| `retrying` | `starting`, `cancelling` |
| `cancelling` | confirmed stop or real finish (§10.14.5) |

Terminal: `rejected`, `succeeded`, `failed`, `deadline_exceeded`, `budget_exceeded`, `expired_in_queue`, `cancelled`.

- Timers (default, bound): inline wait (requested job duration from submit) 60 s → `pending_job` checkpoint; queue 6 h (7 d) → fence, stop, `expired_in_queue`; start 10 min (30 min) → `retrying` (`start_timeout`) only after verified safe stop, else `failed`; deadline 1 h (`compute.maxDeadline`) → SIGTERM, 30 s grace, SIGKILL; cancel grace 30 s (120 s) → SIGKILL; checkpoint deadline = queue + deadline + 10 min; turn timeout 15 min, suspended only by inline wait; log chunks every 5 s or 256 KiB; resync 60 s over `kj-*` objects.
- Deadline starts at first dispatch intent, never resets. Retries count executor restarts only, after fencing, token revocation and proof of no duplicate effect.

## 10.13 Artifacts and logs

- `jobs/<job_id>/`: `logs/<attempt>/<seq>.log.zst` (`compute.logRetention`, 30 d), `artifacts/sha256/<digest>` (`compute.artifactRetention`, 90 d, longer while referenced), `result.json` (`job_id`, attempt, exit code, outcome, usage, cost, artifacts `{path, digest, size, media_type}`, metrics from `/var/run/kumoren/metrics.json`); over `compute.maxArtifactBytes` (5 GiB) or pool quota → `payload_too_large`, outcome unchanged, missing outputs listed.
- Uploads use exact-object hub handles; out-of-path symlinks are skipped and reported.
- Secret hits quarantine artifacts (owner only, never to the model); stdout/stderr are scanned across chunks and redacted before storage or SSE.
- The agent gets `result.json`, a log tail ≤ 200 lines/16 KB and `artifact://<team>/<job_id>/<path>`, never the full log in its prompt. Jobs never write into a live workspace.
- Receipts: declared artifacts the Hub never interprets; missing ones never pass; env values hashed; a check-definition digest differing from the pinned plan disqualifies.

## 10.14 Job ↔ checkpoint join (B07)

- Exactly one resume per live checkpoint. Stop fences first.

### 10.14.1 Invariants

- Origin XOR: `turn_step(turn_id, step_seq, tool_call_id)` or `schedule_occurrence(occurrence_id UNIQUE)`; direct jobs get a fresh Hub `opk`, no checkpoint.
- `(subject, operation_key)` unique; mismatch `409 operation_key_conflict`.
- Job, operation and Oban dispatch commit in one `Repo.transaction` owned by the bridge ([§18.3.2](18-repositories.md#1832-kumoren-hub--control-plane), [ADR-0027](../adr/0027-job-checkpoint-join-one-database.md)).
- One outcome per job (`job_outcomes`, key `job_id`); later writes are `late_event`. Continuations: unique `checkpoint_id` and `job_id`. Both halves lock the job row before the checkpoint, after account locks; epoch-checked ([§4.12](04-planes-and-contracts.md#412-epoch-checked-mutations)).
- Oban arguments go through a Gleam decoder returning `Result`; reload and recheck. Dedup never authorizes another effect.
- Persist `(job_id, attempt, spec_digest, input_generation, dispatch_nonce)` before I/O; one-use start claim; bind UID by CAS.

### 10.14.2 Submit with a checkpoint (default, `wait: checkpoint`)

- One transaction checks epoch, `Authorizer` and budget, inserts operation, job, allocation, `pending_job` checkpoint and `compute_admit`, returns `201`; the turn ends `status: paused`.

### 10.14.3 Inline wait converted to a checkpoint

- `wait: inline` polls ≤ 60 s; a terminal poll selects `inline_selected`, later checkpoint requests get `200 inline_result`. On expiry the runtime requests a checkpoint; whichever half commits second creates exactly one continuation. A turn ending without checkpoint cancels the job (`turn_ended`).
- Outcome first: the checkpoint returns `201` `state: resolved`. Selection is not delivery. Engine commits once by `(turn_id, step_seq, tool_call_id, job_id)`. Never resubmit; recovery reads the operations list. `checkpoint_conflict` needs a different actual checkpoint.

### 10.14.4 Finish

- Terminal evidence records one outcome, settles and resolves an eligible checkpoint atomically. Past deadline the checkpoint becomes `expired` and stop is requested; later outcomes go to job history only.

### 10.14.5 Cancel versus finish

- `POST /api/v1/jobs/{job_id}:cancel` sets `cancel_requested_at` and `cancelling`; the first confirmed terminal write wins; already terminal returns `409`. Job cancel resumes an eligible checkpoint once; revocation never resumes.
- Finished before stop: real outcome with `cancel_requested: true`. A queued job that may have started stays `cancelling` until confirmed stop; hold and exposure stay.

### 10.14.6 Sweeper

- `compute_join_sweeper` (leader, epoch-checked) runs every 60 s, repairs unpaired halves, alerts `KumorenComputeOrphan`, retries continuations undelivered for 10 min.
- Orphans: resume admission only if never dispatched; no deletion by name; `inline_selected` never becomes a continuation; never invent a checkpoint.

### 10.14.7 Crash points

- Every crash or lost ACK yields one job, one outcome and one continuation; duplicate consumption returns `already_resumed`. Retries reuse `checkpoint_id` and `opk`; the reaper treats a checkpointed turn as `paused`, not `lost`.

### 10.14.8 Tests

- Lost ACK, pod kill, duplicate finish, inline race (1,000 runs), cancel race (1,000 runs), failover, key conflict, deadline, workload swap, delayed delivery after Stop; run on real PostgreSQL and kind; zero lost or duplicated continuations.

## 10.15 Screen `11-job`

- State, queue position, cost and log tail; non-owners get `403`.

## 10.16 API summary

- `GET /api/v1/jobs?agent_id=&state=`, `GET /api/v1/jobs/{job_id}`, `…/artifacts` (`GET /api/v1/jobs/{job_id}/artifacts`, handles 5 min) — `job.read`; `…/logs?after=` (`GET /api/v1/jobs/{job_id}/logs?after={seq}`) — `job.logs`; `POST …:cancel` (operation key) — `job.cancel`. Live updates: UI socket topic `job:{id}` ([§17.5](17-web-ui.md#175-event-stream)).
- `GET /api/v1/teams/{team_id}/compute` (`quota.read`), `PUT …/compute-quota` (`PUT /api/v1/teams/{team_id}/compute-quota`, `quota.manage`, within the platform ceiling). MCP: `job.submit|status|logs|cancel`.
- Errors: [§4.9](04-planes-and-contracts.md#49-error-catalogue); `verification_reserve` is `429`.

## 10.17 Failure modes

- Endpoint down: `upstream_error`, nothing reroutes. Gateway down: no model calls, no bypass. Object store down at collect: retried 30 min, then missing outputs listed.

## 10.18 Acceptance

1. A new conversation posting a message gets `model_not_selected`; the gateway access log is empty for it.
2. No value, migration or seed creates a default model (grep of values and seeds).
3. A `model` other than the token's `mdl` is refused with `model_not_allowed`.
4. A model without tool calling is incompatible and unselectable; nothing is chosen silently.
5. A switch mid-turn leaves the running turn on the old model; the next turn uses the new one; the switch is audited.
6. At the team hard limit a new turn gets `quota_exhausted`, a running turn completes within its hold; settled + reserved never exceeds the limit (1 h, 100 concurrent agents).
7. Proven unbilled `429` for 30 s: one `model_busy` notice, one settlement, no duplicate charge; beyond the default wait: `model_busy`, settled 0.
8. A stream cut after 500 output tokens, and Stop during generation, never reduce the charge without final evidence; no resend.
9. Gateway killed mid-stream: the sweeper settles `expired` at the reserved amount; a verified late receipt replaces it.
10. Chain A→B→C settles to the root payer with `chain_id` and `depth`, never above `max_cost`.
11. Agent and job pods cannot open TCP to a model endpoint (postflight).
12. The gateway image has no LiteLLM `enterprise/` file.
13. All §10.14.8 tests pass with zero lost and zero duplicated continuations.
14. A secret in `env` is refused; job tokens never appear in logs, `result.json` or artifacts (100 jobs).
15. Every usage row has `request_id`, `model_requested`, `model_actual`, route, payer, status.
16. A job holds no bucket credential; handles serve one key and method, cannot list, delete or read another key; a protected read outside the hub gate as `job:<job_id>` is refused.
17. A sidecar upload outside declared output paths is refused and reported; each output and log chunk uses its own exact-object PUT handle.
18. One-request budget, `504` before bytes, then retry and fallback: one upstream request. With ambiguous `429`, lost settlement, hold closure, expiry raced with a lower receipt duplicated after rollover: one adjustment in the original period, none in the new. Proven non-dispatch releases all; an unbounded tariff is rejected before I/O.
19. A root with a planned verifier keeps its reserve: a slice blocked only by it, or tagged `purpose: verification` with a non-matching digest or principal, gets `verification_reserve`; the verifier still fits; an exhausted verifier gets `quota_exhausted`; no verifier, no reserve line.
20. The reserve survives a failed verifier attempt and pause; only root close or audited owner release returns it; replay returns the same lines; preview opens no hold.
21. A receipt whose check-definition digest differs from the pinned plan does not qualify; definitions and plan are never read from the candidate checkout; missing, cancelled or lost-attempt receipts are not a pass; env values only hashed; receipts returned via artifact ACLs uninterpreted.

## 10.19 Decision records

- [ADR-0027](../adr/0027-job-checkpoint-join-one-database.md), [ADR-0030](../adr/0030-model-endpoints-gateway-no-default.md), [ADR-0039](../adr/0039-verification-reserve.md).
