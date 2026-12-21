# 10. Models and compute

Models, budgets and the mandatory gateway (B10); jobs and the job ↔ checkpoint join (B07). Wire
forms: [chapter 4](04-planes-and-contracts.md).

## 10.1 Building blocks and provenance

See [§3.2](03-components.md#32-full-provenance-table).

## 10.2 Model endpoint registry

- Endpoint: OpenAI-compatible `base_url` (`api: openai_chat`) registered by a platform admin; none shipped; zero endpoints is valid.
- Endpoint fields: `name`, `auth.secret_ref` (value only in the gateway secret), `locality`, `allowed_teams`, `limits` (`timeout_first_byte_s` 30, `timeout_total_s` 600), `ca: bundle`, `state` (`enabled|disabled|retired`).
- Company profile: `https` only; `http` needs a cluster-internal name and `allow_plaintext: true` (warning). TLS verification cannot be disabled.
- Model fields: `model_id` (= token claim `mdl`), `upstream_name`, `max_output_tokens` (clamps `max_tokens`), probe-only `capabilities`, `usable_for`, `health`, versioned `prices`. No `tool_calling` → no `conversations`.
- Admin API `/api/v1/admin/model-endpoints` (`model.*`, platform admins): register (`Idempotency-Key`), patch (`If-Match`), `:probe`, prices, `:retire`.

## 10.3 Capability probes

- Probes P1 chat, P2 streaming, P3+P4 tool call and round trip (`tool_calling`), P5 parallel tools, P6 JSON; billed to `platform`.
- Run at registration, daily, on demand, on fingerprint change. Health P1 every 60 s, never ahead of users; skips and 429 count neither way.
- Health `healthy` ≤ 5 % errors over 5 min; `degraded` above, or p95 first token > 10 s; `failing` after 3 failed probes; recovery after 2 passes. Health never reroutes.
- Lost `tool_calling`: affected turns get `422 unsupported_capability`.

## 10.4 Model choice and switch — no default model

- No default model, no silent fallback. Until chosen: `409 model_not_selected`, nothing sent.
- Selectable = enabled ∩ team policy ∩ agent profile ∩ caller rights, else `403 model_not_allowed`.
- The gateway routes only to `mdl`, never rewrites; an off-claim route fails and is audited.
- Switch (`PUT /api/v1/conversations/{id}/model`) applies next turn; capability losses need `confirm` (`412`).
- Fallback: off by default; one named model; hub-only, before output, new token and request ID, once.
- Background work with an unavailable model is `skipped` (`model_unavailable`). Platform functions need explicit `platform.models.<function>`.
- Retired model: `409 model_unavailable`. Responses carry `x-kumoren-model-actual` and route headers.
- Screen `04-model-select`: empty state "No model selected — choose one to start."

## 10.5 Prices

- Per million input, output and cached tokens; per vCPU-, GiB- and GPU-hour; artifact GiB-month.
- One `billing.currency` (`USD`); versioned by `effective_from`; priced at reservation; settled rows immutable.

## 10.6 Budgets, quotas and fuses

- Person and team monthly limits (team soft alert, hard refusal) give `quota_exhausted` at reservation; running turns keep their hold.
- Fuses: `turn.maxTokens`, `turn.maxCost`, chain `max_cost` ([§7.4.4](07-team-agents-and-tasks.md#744-what-a-hop-inherits)), job `limits.budget` (`budget_exceeded`), pool quotas.
- Job and model holds share one root-payer balance. Artifact storage exhaustion blocks new writes, never reads.

## 10.7 Reservation and settlement

- Reserve before, settle after, per unique `request_id`; unreservable requests are not sent.
- Hard limits need a verified upper bound; unbounded routes are refused. Bind route and tariff at reservation; rerouting needs a fresh reservation.

### 10.7.1 Records

- One quota ledger, no side ledger: `budget_counters`, `holds`, `reservations`, `usage` (unique `request_id`, `model_requested`, `model_actual`, route, payer).
- Every reservation is a hold, including owner `reserve` (`purpose: verification`, `binding` = verifier digest/principal); no reserve without a verifier ([ADR-0039](../adr/0039-verification-reserve.md)).
- Lock order: platform, team, person, then holds root first.
- Payers: human root → billing team and person; team schedule or eval → team; service trigger → sponsoring team; probes → platform. Children inherit the root; no rebilling.

### 10.7.2 Holds

- One root per execution; `settled + reserved ≤ limit` on every account.
- Turns reserve `min(turn.maxCost, balance)`; below `models.minRequestTokens` (2,000) defer ≤ 60 s, then `quota_exhausted`.
- Job submit earmarks `limits.budget`; slices never grow.
- The verification reserve is excluded from others' free funds; only binding-matching slices draw it; others blocked only by it get `verification_reserve`, an exhausted verifier `quota_exhausted`. It survives failed attempts and pauses until root close or audited release.

### 10.7.3 Request path

- Verify token, reserve after live authorization ([§5.4.4](05-identity-and-security.md#544-authority-lifetimes)), clamp, revalidate before every send, settle with evidence.

### 10.7.4 Settlement by outcome

- Unknown billing consumes the maximum; zero needs proof of no billing. Proven unbilled `429` waits per `Retry-After` up to `models.busyMaxWaitS` (60 s) with a `model_busy` notice.
- `failed_before_output`, `stream_broken`, `client_aborted`, `fuse_hit`, `expired` (timeout + 5 min) settle at the maximum pending final evidence; no automatic resend; every billable retry needs a new `request_id`.
- One usage row per `request_id`, forward-only CAS; deltas at the original price and period; conflicting evidence is quarantined.

### 10.7.5 Consistency checks

- Hourly reconciliation; drift alerts `KumorenUsageCounterDrift`.

## 10.8 Model gateway

- Gleam policy proxy (sole ingress) before an isolated MIT-core LiteLLM transport holding provider keys.

### 10.8.1 Mandatory in the company profile (B10)

- `modelGateway.enabled: false` is rejected; only the transport is replaceable (`modelGateway.external`: allowlisted in-zone service, mutual auth, conformance suite in postflight).
- No bypass: failures give `503`. Only the transport reaches endpoints ([§11.3](11-company-infrastructure.md#113-ports-and-permissions-matrix)).

### 10.8.2 The policy proxy

- Transport retries and fallback off; LiteLLM `enterprise/` files fail the build.

### 10.8.3 Gateway failure modes

- Reserve unreachable (2 s): `503`. Revoked principal: denied.

## 10.9 Screen `18-quotas`

- Reserved, settled and limits per person, team, pool and model; members see their own row.

## 10.10 Compute plane: queue and executors

- Job when GPU, beyond `terminal` limits or over two minutes.
- Oban `compute_admit` and `compute_dispatch`; fair-share admission without preemption.
- Executors `kubernetes` (Job `kj-<job_id>-<attempt>`, `backoffLimit: 0`) and `local` (rootless Podman).

## 10.11 Job spec `kumoren.dev/job/v1`

- Strict schema; required `image`, `command`, `resources`, `limits.budget`, `idempotency_key`.
- Tags pinned to digests; secrets in `env` refused; `limits.retries` 0–3, infrastructure only.
- Request hash: canonical spec without `idempotency_key`, before tag resolution.

### 10.11.1 Source secrets versus job tokens

- Jobs hold scoped tokens, never source secrets or S3 credentials ([§11.8](11-company-infrastructure.md#118-object-storage)).

## 10.12 Job lifecycle and timeouts

- Defaults (bound): inline wait 60 s; queue 6 h (7 d); start 10 min (30 min); deadline 1 h (`compute.maxDeadline`), SIGTERM, 30 s grace; checkpoint deadline = queue + deadline + 10 min; resync 60 s.
- Restart only after fencing, token revocation and proof of no duplicate effect; deadlines never reset on retry.

## 10.13 Artifacts and logs

- `jobs/<job_id>/`: logs 30 d, artifacts 90 d, `result.json`; over 5 GiB fails with `payload_too_large`.
- Outputs are secret-scanned. Missing verification receipts never pass.

## 10.14 Job ↔ checkpoint join (B07)

- Exactly one resume per live checkpoint. Stop fences first.

### 10.14.1 Invariants

- `(subject, operation_key)` unique; mismatch `409 operation_key_conflict`.
- Job, operation and Oban dispatch commit in one `Repo.transaction` owned by the bridge ([§18.3.2](18-repositories.md#1832-kumoren-hub--control-plane), [ADR-0027](../adr/0027-job-checkpoint-join-one-database.md)).
- One outcome per job; epoch-checked ([§4.12](04-planes-and-contracts.md#412-epoch-checked-mutations)).

### 10.14.2 Submit with a checkpoint (default, `wait: checkpoint`)

- One transaction checks epoch, `Authorizer` and budget, inserts operation, job, allocation, `pending_job` checkpoint and `compute_admit`, returns `201`; the turn ends `paused`.

### 10.14.3 Inline wait converted to a checkpoint

- `wait: inline` polls ≤ 60 s; a terminal poll selects `inline_selected`, later checkpoint requests get `200 inline_result`. On expiry the runtime requests a checkpoint; whichever half commits second creates exactly one continuation. A turn ending without checkpoint cancels the job (`turn_ended`).

### 10.14.4 Finish

- Terminal evidence records one outcome, settles and resolves an eligible checkpoint atomically. Past deadline the checkpoint becomes `expired` and stop is requested; later outcomes go to job history only.

### 10.14.5 Cancel versus finish

- `POST /api/v1/jobs/{job_id}:cancel` sets `cancelling`; the first confirmed terminal write wins; already terminal returns `409`. Job cancel resumes an eligible checkpoint once; revocation never resumes.

### 10.14.6 Sweeper

- `compute_join_sweeper` (leader, epoch-checked) runs every 60 s, repairs unpaired halves, alerts `KumorenComputeOrphan`, retries continuations undelivered for 10 min.

### 10.14.7 Crash points

- Every crash or lost ACK yields one job, one outcome and one continuation; duplicate consumption returns `already_resumed`.

### 10.14.8 Tests

- Lost ACK, pod kill, duplicate finish, inline race (1,000 runs), cancel race (1,000 runs), failover, key conflict, deadline, workload swap, delayed delivery after Stop; run on real PostgreSQL and kind; zero lost or duplicated continuations.

## 10.15 Screen `11-job`

- State, queue position, cost and log tail; non-owners get `403`.

## 10.16 API summary

- `/api/v1/jobs` read, logs, artifacts, `:cancel`. Errors: [§4.9](04-planes-and-contracts.md#49-error-catalogue).

## 10.17 Failure modes

- Endpoint or gateway down: calls fail, nothing reroutes.

## 10.18 Acceptance

1. No default model in values or seeds; unselected conversations get `model_not_selected` and send nothing.
2. A `model` other than `mdl` is refused; tool-less models are not selectable; switches apply next turn and are audited.
3. Settled + reserved never exceeds the limit (100 concurrent agents, 1 hour).
4. Busy, cut-stream, Stop and gateway-kill cases never under-charge or resend.
5. Pods cannot reach model endpoints; no LiteLLM `enterprise/` file.
6. All §10.14.8 tests pass.
7. Secrets in `env` are refused; tokens never appear in logs or artifacts; handles are exact-object.
8. Verification reserve and receipt rules hold.

## 10.19 Decision records

- [ADR-0027](../adr/0027-job-checkpoint-join-one-database.md), [ADR-0030](../adr/0030-model-endpoints-gateway-no-default.md), [ADR-0039](../adr/0039-verification-reserve.md).
