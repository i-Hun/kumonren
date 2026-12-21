# 10. Models and compute

Purpose. This chapter specifies how Kumoren reaches language models and how it runs heavy work.
The first half covers the model endpoint registry, capability probes, the user's explicit model
choice, prices, budgets, and quota reservation and settlement at the mandatory model gateway
(closes review **B10**). The second half covers the compute plane: the queue, the job spec
`kumoren.dev/job/v1`, grants, artifacts, timeouts, and the join of a finished job with the
`pending_job` checkpoint of the turn that submitted it (closes review **B07**). The wire forms of
the Runtime API, the gateway API, the error envelope and operation keys are owned by
[chapter 4](04-planes-and-contracts.md); this chapter uses them and adds only model and compute
specifics.

Reservation regression: change price and route between hold and dispatch. Bind the concrete
route and tariff revision at reservation, settle against that revision, deny revoked routes and
require a fresh authorized reservation before any reroute; never spend the old hold twice.

## 10.1 Building blocks and provenance

| Component | Provenance |
|---|---|
| Isolated model transport | LiteLLM (MIT core only, `enterprise/` excluded) — adopt — https://github.com/BerriAI/litellm |
| Kumoren model gateway policy proxy (turn token check, model policy, reservation, settlement, route record) | own, no reference |
| OpenAI-compatible chat completions API (wire format of every model endpoint) | OpenAI API reference — adopt — https://platform.openai.com/docs/api-reference/chat |
| Model endpoint registry, capability probes, price table | own, no reference |
| Quota reservation and settlement, usage rows | Databricks system tables — idea — https://docs.databricks.com/aws/en/admin/system-tables/ |
| Durable queue, schedules, sweepers | Oban (open-source edition) — adopt — https://github.com/oban-bg/oban |
| Job spec `kumoren.dev/job/v1`, executor interface, job↔checkpoint join | own, no reference |
| `kubernetes` executor backend | Kubernetes Job — adopt — https://kubernetes.io/docs/concepts/workloads/controllers/job/ |
| `local` executor backend | Podman (rootless) — adopt — https://github.com/podman-container-tools/podman |
| Required cost tags on compute pools | Databricks compute policies — idea — https://docs.databricks.com/aws/en/admin/clusters/policies |
| Pull runner protocol (not in v1) | GitLab Runner — idea — https://docs.gitlab.com/runner/ |
| Artifacts, logs and inputs in object storage | Amazon S3 API — adopt — https://docs.aws.amazon.com/AmazonS3/latest/API/Welcome.html |

Rejected alternatives for the gateway (Envoy AI Gateway, a gateway of our own) and for the compute
core (DAG engines, Ray, Slurm as a requirement) are compared in
[references.md](../references.md) and [ADR-0013](../adr/0013-control-and-compute-planes.md); they
are not repeated here.

## 10.2 Model endpoint registry

A **model endpoint** is one OpenAI-compatible HTTP base URL registered by a platform admin. Kumoren
ships no model and no endpoint. An install with no registered endpoint is valid; agents then cannot
run turns, and the UI says so.

### 10.2.1 Endpoint record

| Field | Type | Rules |
|---|---|---|
| `endpoint_id` | string, `mep_…` | assigned by the hub |
| `name` | string, unique | shown in `04-model-select` (e.g. `internal-vllm`) |
| `base_url` | URL | `https` required in the company profile; `http` only for a cluster-internal service name and only when the admin sets `allow_plaintext: true`, which postflight reports as a warning |
| `api` | enum | `openai_chat` in v1 (`POST {base_url}/chat/completions`); other dialects are out of v1 |
| `auth` | object | `{type: bearer\|header\|none, secret_ref}`; `secret_ref` names a key in the model gateway secret; the value never enters the hub database ([chapter 5](05-identity-and-security.md#511-secrets-and-the-vault)) |
| `locality` | enum | `internal` (served inside the company network) or `external` (a provider outside it); used by team policies |
| `allowed_teams` | list or `*` | which teams may route to it; a team's key registered as its own endpoint restricted to that team is the v1 form of bring-your-own-key |
| `limits` | object | `max_concurrency`, `requests_per_minute`, `timeout_first_byte_s` (default 30), `timeout_total_s` (default 600) |
| `ca` | enum | `bundle` (the installation CA bundle, [chapter 11](11-company-infrastructure.md#115-tls-and-the-ca-bundle)); there is no option to disable verification in the company profile |
| `state` | enum | `enabled`, `disabled`, `retired`; only `enabled` endpoints route |
| `models` | list of model records | see 10.2.2 |

### 10.2.2 Model record

| Field | Rules |
|---|---|
| `model_id` | `mdl_…`, assigned by the hub; the turn token claim `mdl` carries it |
| `upstream_name` | exact name sent in the `model` field to the endpoint |
| `display_name` | shown to users |
| `context_window`, `max_output_tokens` | declared by the admin; the gateway clamps `max_tokens` to `max_output_tokens` |
| `tokenizer` | optional verified `{id, version}` for this route; absent or stale → maximum or refusal (§10.7), never final billing evidence |
| `prices` | reference to the current price version (10.5) |
| `capabilities` | written only by probes (10.3): `chat`, `streaming`, `stream_usage`, `tool_calling`, `parallel_tool_calls`, `json_mode`; never typed by an admin |
| `usable_for` | subset of `conversations`, `platform_functions`, `evals`; a model without `tool_calling` cannot hold `conversations` |
| `health` | `unknown`, `healthy`, `degraded`, `failing` (10.3.3) |
| `state` | `enabled`, `disabled`; disabling does not delete usage history |

Registry changes are versioned rows; usage rows reference the model and price version that were
current when the request was reserved, so history survives renames and price changes.

### 10.2.3 Admin API

| Method and path | `Authorizer` action | Purpose |
|---|---|---|
| `GET /api/v1/admin/model-endpoints` | `model.endpoint.read` | list endpoints, models, capabilities, health |
| `POST /api/v1/admin/model-endpoints` | `model.endpoint.manage` | register an endpoint (`Idempotency-Key` required); a capability probe starts immediately |
| `PATCH /api/v1/admin/model-endpoints/{endpoint_id}` | `model.endpoint.manage` | change limits, teams, state; `If-Match` ETag |
| `POST /api/v1/admin/model-endpoints/{endpoint_id}:probe` | `model.endpoint.manage` | run the capability probe now |
| `PUT /api/v1/admin/model-endpoints/{endpoint_id}/models/{model_id}/prices` | `model.price.manage` | add a new price version with `effective_from` |
| `POST /api/v1/admin/model-endpoints/{endpoint_id}:retire` | `model.endpoint.manage` | stop routing; conversations using its models get a notice (10.4.4) |

The provider key itself is written into the model gateway secret by the operator (Kubernetes Secret
or an external secret store); the API only references it. A team admin may not register endpoints;
the action list of [chapter 5](05-identity-and-security.md#542-actions) gives `model.*` management
to platform admins only.

## 10.3 Capability probes

A listing from `GET /models` proves nothing about tool calling or streaming. Kumoren therefore
probes every model with real requests through the model gateway, using a platform probe principal
whose usage is recorded under the platform account, not under any team.

### 10.3.1 Probe set

| Probe | Request | Pass condition | Capability written |
|---|---|---|---|
| P1 chat | non-streaming completion, `max_tokens: 8`, prompt "reply with OK" | `200`, one choice, non-empty content, `usage` present | `chat` |
| P2 streaming | same with `stream: true` and `stream_options.include_usage: true` | SSE chunks, a final `[DONE]`; usage chunk present or absent | `streaming`; `stream_usage` if the usage chunk arrives |
| P3 tool call | one fixed tool `kumoren_probe_echo(value: string)`, `tool_choice: required` | a tool call with that name and arguments that parse as JSON and validate against the schema | `tool_calling` |
| P4 tool round trip | P3 followed by the tool result message | final answer contains the echoed value | `tool_calling` stays true only if P4 also passes |
| P5 parallel tools | two tools, a prompt that needs both | two tool calls in one message | `parallel_tool_calls` |
| P6 JSON mode | `response_format: {type: json_object}` | content parses as JSON | `json_mode` |

A model passes P3 only if P4 passes as well; a model that emits a tool call but cannot consume the
result is not usable by the Engine. Probe prompts and expected answers are fixed in the release and are
part of the eval suite ([chapter 14](14-performance-and-quality.md)).

### 10.3.2 When probes run

- **Capability probe** (P1–P6): at registration, daily at a time set by `models.probeTime`, on
  demand (`:probe`), and when the gateway sees a change of `system_fingerprint` or of the upstream
  `model` field in responses. Results are versioned with time and gateway version.
- **Health probe** (P1 only): every 60 s per enabled model. Use the platform account and
  low-priority probe quota within endpoint limits, never queue ahead of users. Skip on saturation;
  skips, local limits and 429 count neither as failures nor successes in any health window.
  Saturate a single slot for 15 minutes: no false `failing` or user displacement.

If a capability probe removes `tool_calling` from a model that conversations use, the model moves to
`usable_for` without `conversations`; every conversation that selected it receives a notice and
its next turn is refused with `unsupported_capability` (`422`, [chapter 4](04-planes-and-contracts.md#49-error-catalogue)).
No other model is chosen for the user.

### 10.3.3 Health

| Health | Rule | Effect |
|---|---|---|
| `unknown` | no probe result yet (just registered) | not selectable; `04-model-select` shows "probing" |
| `healthy` | last health probe passed and the error rate of real traffic over 5 min ≤ 5 % | selectable |
| `degraded` | error rate above 5 % over 5 min, or p95 first-token latency above `models.degradedLatencyS` (default 10 s) | still selectable, with a warning |
| `failing` | 3 consecutive failed health probes, or 100 % errors for 1 min | selectable but the warning says requests will fail; turns are not rerouted |
| recovery | 2 consecutive passed probes and error rate ≤ 5 % | back to `healthy` |

Health never changes which model a turn uses. It only informs the user and the alerts of
[chapter 14](14-performance-and-quality.md).

## 10.4 Model choice and switch — no default model

Owner decision 7 is binding: **there is no default model** and **no silent fallback**. The
operator registers endpoints; the user explicitly picks one allowed model per conversation and can
switch on request. This also settles the earlier open question about a default model endpoint for
the pilot: the pilot has no default model either. The pilot team's operator registers the endpoints
the team uses, and each member picks a model on first use.

### 10.4.1 Rules

1. A conversation has `model_id` = null until the user picks one. While it is null, the hub accepts
   no input for that conversation: `POST /api/v1/conversations/{id}/messages` returns `409
   model_not_selected` and the composer is disabled with the text of the empty state. Nothing is sent
   to any model.
2. The list offered to a user is the intersection of: models with `state: enabled` and
   `conversations` in `usable_for`; the team's model policy (`allowed_models`, `locality`); the
   agent profile's allowed models; for a team or service agent, the agent profile **and** the caller's
   rights ([chapter 7](07-team-agents-and-tasks.md)). A model outside the intersection cannot be
   selected (`403 model_not_allowed`).
3. The selected model is written into the turn token claim `mdl` at dispatch. The model gateway
   routes a request **only** to the model in `mdl`. A request with another `model` value is rejected
   with `403 model_not_allowed`; the gateway does not rewrite it.
4. **Switching** (`PUT /api/v1/conversations/{id}/model`) applies from the next turn. The running
   turn keeps its turn token and model. The response lists the capability differences the user must
   confirm (`confirm: ["no_streaming"]`); the request is refused with `412 precondition_failed`
   until the client echoes the confirmation.
5. **Fallback** is off by default and exists only as an explicit, per-conversation setting naming one
   fallback model that also satisfies rule 2. When it fires, the turn shows "answered by X because Y
   failed", the usage row records `model_requested` and `model_actual`, and the cost is charged at
   the fallback model's price. A team policy may forbid fallback entirely.
   Only the hub may activate it, before any output or tool dispatch, after a definitive primary
   failure and settlement. Recheck policy and budget, fence the old token, issue a fresh token
   with `mdl` set to the named fallback and open a new request ID for the same logical turn.
   No second switch. The gateway never substitutes a model under the original claim.
6. **Background work** (schedules, continuations, delegated calls) uses the model stored on the
   conversation or schedule when it was created or last switched. If that model is no longer
   allowed, retired or incompatible, the run is `skipped` with reason `model_unavailable` and the
   owner is notified; nothing is substituted.
7. **Platform functions** that need a model (for example the summariser used by the knowledge
   indexer) use a model the operator configures explicitly per function in values
   (`platform.models.<function>`). If unset, the function is off and the admin screen says so. This
   is a configuration, not a default offered to users.

The selected route covers every Engine request, including retries, context compression and
children. The model decides strategy and working context within the budget. Full results stay
separate behind the hub read gate. A switch revalidates context limits, tool support and source
rights without replacing the session, resetting spend, rewriting audit or replaying checkpoints.
An actual route outside the authorized claim fails the turn and is audited.

### 10.4.2 Actual route

Every response through the gateway carries headers `x-kumoren-request-id`,
`x-kumoren-model-actual`, `x-kumoren-route` (`gateway → <endpoint name> / <upstream name>`) and, if
it applied, `x-kumoren-fallback`. The runtime puts them into the `usage` event
([chapter 4](04-planes-and-contracts.md#47-event-schema)); the gateway settlement is the
authoritative row. The audit log keeps the route with the turn for the audit retention setting
(default 400 days, [chapter 5](05-identity-and-security.md#512-audit-and-break-glass)).

### 10.4.3 Model API for users

| Method and path | Purpose |
|---|---|
| `GET /api/v1/models?conversation_id={id}` | models the caller may select for this conversation, with capabilities, health, prices, and the reason for each model that is listed but disabled |
| `GET /api/v1/model-endpoints` | endpoint names, type, registered by, health (no URLs or keys) |
| `PUT /api/v1/conversations/{id}/model` | select or switch: `model_id`, `confirm`, optional `fallback_model_id`; operation key required |
| `GET /api/v1/turns/{turn_id}` | details including requested model, actual model, route, fallback, latency and cost |

### 10.4.4 Endpoint or model removed

When an admin disables or retires a model that conversations use, the hub sets their
`model_state` to `unavailable`, shows a banner, and refuses new turns with `409 model_unavailable`
until the user chooses. A turn already running finishes its current model request; its next
request is refused by the gateway and the turn ends with the same code.

### 10.4.5 Screen `04-model-select`

![Model selection](mockups/04-model-select.png)

Role: member (selects for own conversations); platform admin registers endpoints in the admin area,
not here. Actions: choose a model, confirm or cancel a switch, open the actual route of the last
turn. The top banner states the empty state verbatim: "No model selected — choose one to start.
Nothing is sent until you pick a model; there is no default, and no fallback happens silently."

The **Registered endpoints** table shows name, type (`OpenAI-compatible`), who registered it and
health with probe time; "probes run every 60 s; degraded means errors above 5 % for five minutes;
the endpoint stays selectable with a warning". The **Models** table shows model, endpoint, tool
calling, streaming, context window, price per million input and output tokens, and a Choose
button. A model without tool calling (`summarizer-mini` in the mockup) shows the reason
"incompatible with agents" and remains available to the knowledge indexer as a platform function.
A model without streaming (`moonshot-v1-8k`) is selectable; the **switch confirmation** says the
switch applies from the next turn, the current turn is unaffected and keeps its turn token, replies
arrive at the end because streaming is not supported, and states the new price. The **actual
route** panel shows the requested model, the actual model, fallback (`none`), first-token and total
latency, tokens and cost of the last turn.

API calls: `GET /api/v1/models?conversation_id=…`, `GET /api/v1/model-endpoints`,
`PUT /api/v1/conversations/{id}/model`, `GET /api/v1/turns/{turn_id}`.

States:

| State | Shown | Cause |
|---|---|---|
| Loading | "Probing three endpoints… capability probe for partner-llm still running" | health `unknown` or a capability probe in progress |
| Empty | "No model selected — choose one to start. No default, no silent fallback." | `model_id` is null |
| Denied | the endpoint "requires finance-ops budget approval; your team has no route to it" | team policy excludes the endpoint (`403 model_not_allowed`) |
| Error | "internal-vllm returned 503 for 40 s — probe failed; the previous route is kept for the current turn" | health `failing`; nothing is rerouted |
| Recovery | "Probe recovered at 09:41; the gateway stops reporting degraded" | two passed probes |

## 10.5 Prices

Kumoren is not a billing system; it records cost so that budgets and chargeback work. Prices are
set by platform admins per model and per compute resource class.

| Price item | Unit | Fields |
|---|---|---|
| Model input tokens | per 1,000,000 tokens | `input_per_m` |
| Model output tokens | per 1,000,000 tokens | `output_per_m` |
| Model cached input | per 1,000,000 tokens | `cache_read_per_m` (defaults to `input_per_m` when the endpoint does not report cache use) |
| Compute vCPU | per vCPU-hour | per pool |
| Compute memory | per GiB-hour | per pool |
| GPU | per GPU-hour | per GPU class (e.g. `l4`, `a100`) |
| Storage of artifacts | per GiB-month | per installation |

Rules: one currency per installation (`billing.currency`, default `USD`); prices are versioned with
`effective_from`; a request is priced with the version current at reservation time; an internal
endpoint may be priced at zero or at an internal rate. Changing a price never rewrites settled rows.
The probe principal's usage and platform functions are charged to a `platform` account that has its
own limit.

## 10.6 Budgets, quotas and fuses

| Level | Limit | Period | Enforced by | On reach |
|---|---|---|---|---|
| Person | money (`person.limit`), default set per team | calendar month (`billing.period`) | hub at reservation | new turns of that person get `quota_exhausted`; running turns continue within their hold (10.7.2) |
| Team | soft and hard money limit | month | hub at reservation | soft: alert to team admins and a banner; hard: new turns and jobs of the team are refused |
| Turn fuse | tokens and money per turn (`turn.maxTokens`, `turn.maxCost`) | one turn | gateway via the turn hold | the next request is refused; the turn ends with a message naming the fuse |
| Delegated call | `max_cost` of the root call ([chapter 7](07-team-agents-and-tasks.md#744-what-a-hop-inherits)) | one chain | hub at reservation | the hop is refused with `quota_exhausted` |
| Job | `limits.budget` of the job spec | one job | hub at submit, admission, every lease and model request | job stopped with `budget_exceeded` |
| Compute pool | concurrent vCPU, memory, GPU count; GPU-hours per period; artifact storage | concurrent / month | hub admission | job stays `queued` (concurrent) or is refused (period) |

A team admin can set person limits and team limits up to the platform ceiling for that team
(`PUT /api/v1/teams/{team_id}/budget`); raising above the ceiling needs a platform admin. All limit
changes are audit events. Job holds and model holds draw from one root-payer balance under one
lock; exhausting it stops both paths, regardless of which path consumed it. Artifact storage is a
separate installation-level period budget: retention or a reference may extend lifetime, never the
price cap. On exhaustion new artifact collection and new publish fail closed; retained artifacts
stay readable and are never deleted to make room. Test concurrent job holds and turns on the last
unit: one is refused before dispatch; storage exhaustion blocks new collection, not reads.

## 10.7 Reservation and settlement

Money is reserved before a request and settled after it by a unique `request_id`. A request that
cannot be reserved is not sent. A hard limit (B10) requires a verified upper bound on all
billable units and prices for the actual route, including cache rates, hidden generation, fees
and rounding. Reserve with the model's declared tokenizer and a worst-case token count; an
endpoint without a declared tokenizer is reserved at its maximum context or refused under a hard
cap. Refuse unbounded routes under a hard cap; estimates are for reporting only.
Disable transparent retries and rerouting that could incur additional charges.

### 10.7.1 Records

| Record | Key | Contents |
|---|---|---|
| `budget_counters` | `(account, period)` | `limit`, `reserved`, `settled`; one row per person, team, platform account; updated with `SELECT … FOR UPDATE` |
| `holds` | `hold_id` | `root_id`, `parent_id`, owner (`turn_id`, `call_id`, `job_id` or `reserve` with `purpose` and `binding`), payer accounts, `amount`, `drawn`, `state` (`open`, `closed`) |
| `reservations` | `request_id` unique | `hold_id`, model and price version, period, maximum cost, `max_tokens`, `state`, `expires_at` |
| `usage` | `request_id` unique | evidence reference, provisional flag, observed or final tokens (input, output, cache), cost, `model_requested`, `model_actual`, route, status, chain ids, payer, person, team, agent, skill |

Owner kind `reserve` is a protected sub-allocation in the same tree: `purpose` is the closed v1
value `verification`, and `binding` is the resolved verifier image digest (plus the verifier agent
principal for an agent turn). The caller copies the binding from the pinned plan at root creation
([ADR-0039](../adr/0039-verification-reserve.md)); one ledger, same accounts and lock, no second
charge, no new endpoint.

Bind the immutable root at intent creation, independently of the configurator. Lock account-period
rows in platform, team, person order (then ID), then descendant holds root first. Charge the same
amount against each applicable limit, not separate invoices. Reject missing bindings.

| Root | Accounts debited |
|---|---|
| Human including personal eval, personal schedule or board offline grant | selected billing team and that person |
| Checked team schedule or team eval | granting team only |
| Service's own authorized trigger | bound sponsoring team only |
| Internal probe/platform function or platform eval | platform only |

Interactive start is human; Run now executes the pinned schedule grant only with separate
permission to exercise it. No switch on failure. Children inherit the root even across teams;
owner changes require fresh authorization, never rebilling. Test overnight and manual starts,
exhaust each account independently, change owner and replay a lost ACK: identical payer and
one debit or denial. Never infer a person from an administrator contact.

### 10.7.2 Holds

One root reservation per independent execution, not per hop. In §10.7.1 lock order enforce
`settled + reserved ≤ limit` on every applicable account after each commit. Reject a limit cut
below that exposure. Count each unit once: free inside the reservation, assigned to one child,
encumbered by one request or lease, or settled (including provisional). `hold` below means an
allocation in this tree, never another balance. Pin currency, tariffs and period at root creation.

- At root turn dispatch reserve `min(turn.maxCost, least available account balance)`. Below the
  price of `models.minRequestTokens` (default 2,000 output tokens) defer for at most 60 s under
  [§4.6](04-planes-and-contracts.md#46-turn-lifecycle), then fail `quota_exhausted`.
- Atomically transfer free parent funds into a call slice capped by §7.4.4, then into child turn
  slices capped by their fuses. At job submit earmark the entire `limits.budget` from the enclosing
  allocation (including direct turn jobs); admission only converts that slice. A direct scheduled
  job without a turn opens its own root for that amount. If free funds at the root are insufficient,
  extend that same root **only by the shortfall** within account headroom and all enclosing
  grant and chain caps, or refuse before dispatch. Never enlarge a delegated slice; apply
  §7.4.4 to the funded parent before transfer. Never increase a model turn fuse this way.
- **Verification reserve.** When the pinned plan has a verifier, root creation may add one child
  line owned `reserve` with `purpose: verification` and `binding` equal to the resolved verifier
  image digest plus the verifier agent principal for an agent turn (§10.7.1); no reserve line
  exists when the plan has no verifier. Open protected sub-allocations are excluded from free
  funds available to any other slice: `root free − open protected sub-allocations`, and the
  shortfall extension above is computed only against unreserved free funds. A slice declaring
  `purpose: verification` draws from the reserve first, then ordinary free funds, then by the
  shortfall extension, only when its resolved job spec matches the binding (resolved digest,
  never the submitted tag; principal for an agent turn). A non-verification slice, or a slice
  whose resolved spec does not match the binding, that is blocked only by the protected minimum
  is refused before dispatch with `verification_reserve` (details: root, purpose, reserved
  amount); a verifier that exhausts the reserve and ordinary funds gets the ordinary
  `quota_exhausted`. The verifier runs inside the same root as a job of the run or a delegated
  call; a separate execution opens its own root and gains nothing. The reserve stays open until
  root close or an explicit audited release by the run owner, a failed verifier attempt does not
  release it, a pause pins it, replay returns the same line, and a continuation inherits it like
  any outstanding allocation. Preview computes the reserve without opening it or any hold.
  Test an implementation job tagged `verification` with a non-matching resolved digest or
  principal refused from the reserve, a verifier retry after an infrastructure failure that
  still fits, and pause → continuation keeping the reserve.
- Key transfers by operation and owner; replay returns the same slice. Pause pins descendants;
  return only free funds at close. A continuation inherits outstanding allocations and caps;
  reallocate its turn slice under the same locks, never reset chain spend or reclaim job exposure.
  Rejection requires proof of non-dispatch before release. Test with exactly one turn's balance:
  race A→B→job and a direct job against A's model draw; transfers fit without a second debit,
  conflicting excess fails. Repeat across pause, lost ACK and period rollover.

Before each lease, earmark the sum over resources of requested enforced units × price per quantum
× ceil((maximum billable lifetime including startup + guaranteed stop delay)/quantum), rounded up
in minor units plus maximum fees. Require an enforceable time and price ceiling or reject under
hard cap. Installation overhead outside metered leases belongs to the operator, not user holds.
Under the same hold lock require paid + outstanding model maxima + compute exposure (including
lost leases) + proposed charge ≤ the assigned job slice. Replace exposure by final charges only on definitive
evidence; no release on eviction, cancel request or turn exit. Test GPU-only overrun before start,
racing model reserve, delayed kill, replacement lease, rollover and late invoice against this invariant.
### 10.7.3 Request path

1. The runtime (or job) sends an OpenAI-compatible request to the gateway with the turn or job token.
2. The Gleam policy proxy verifies the token locally (signature, audience, expiry, `mdl`), assigns
   `request_id` (`req_<uuidv7>` per potentially billable attempt) and computes a conservative
   maximum from bounded input at the highest applicable rate, enforced generation cap and all
   other charges (§10.7).
3. The policy proxy calls `POST /internal/v1/usage:reserve` ([chapter 4](04-planes-and-contracts.md#48-gateway-api-and-turn-token)).
   After live authorization (§5.4.4) the hub draws the maximum from the hold. If the hold cannot cover it, the hub returns a smaller
   `max_tokens` that it can cover, or `quota_exhausted` when even `models.minRequestTokens` does not
   fit. The gateway clamps `max_tokens` to the returned value.
4. Before every send (including retries after waits), revalidate live authority and reservation
   at the hub; deny on loss and reconcile. The gateway forwards the request to the endpoint, streams the answer back, and counts output.
5. On completion or failure the proxy calls `POST /internal/v1/usage:settle` with observed usage,
   route, status and evidence. Mark unconfirmed fields (including `model_actual`) unknown; never
   infer the billed amount from bytes delivered. Apply §10.7.4 before releasing any difference.

### 10.7.4 Settlement by outcome

| Outcome | `status` | Settled amount | Notes |
|---|---|---|---|
| Normal completion | `completed` | verified final charge, otherwise maximum | require trustworthy final usage under the pinned tariff |
| Proven non-billable `429` within bounded wait | (no settlement yet) | — | wait under the same reservation and `request_id` per `Retry-After` up to `models.busyMaxWaitS` (default 60 s); send `model_busy` notice |
| `429` at wait limit or without proof of non-billing | `rejected_busy` | zero only with proof, otherwise maximum | return `model_busy`; no automatic wait-loop resend on ambiguity |
| Error before first byte (502/503/504, connect error) | `failed_before_output` | maximum unless proven unbilled or final charge known | retry subject to [§4.15](04-planes-and-contracts.md#415-retry-rules) |
| Stream broken after output began | `stream_broken` | maximum pending final evidence | record observed counts as estimates; no automatic retry |
| Stop or cancellation | `client_aborted` | maximum pending final evidence | close upstream; generation may continue |
| Endpoint without `stream_usage` | `completed` | maximum pending final evidence | gateway counts are estimates only |
| Gateway crashed or lost the request | `expired` | maximum pending final evidence | sweeper at `expires_at` (request timeout + 5 min); flag for review |
| Fuse before reserve | — | — | reservation refused; turn ends with `quota_exhausted` and `details.scope: turn_fuse` |
| Fuse between chunks | `fuse_hit` | maximum pending final evidence | close upstream, stop delivery, no resend; test at token 500 with late billing |
| Nested delegated call | as above | charged to the root payer | the row carries `chain_id`, `call_id`, `parent_call_id`, `depth` and the payer |
| Model call from a job | as above | drawn from the job slice of the root reservation | the row carries `job_id` |

**Unknown billing consumes the maximum.** Keep the entire reservation unavailable until settled;
move it atomically to a provisional charge at the maximum if evidence is missing. Zero requires
proof of no billing (e.g. verified no dispatch or authoritative rejection). Stop, timeouts, hold
closure and period rollover never release an unresolved amount. Every potentially billable retry,
including fallback, needs a new `request_id` and draw from the remaining allocation only.

Lock counters, holds (§10.7.1), then reservation. One usage row per `request_id`:
CAS open to provisional or final, or provisional to final on a verified matching receipt. Use a
separate HTTP idempotency key per evidence revision; apply only the delta at the original price
and period. Return unused funds to the open hold or, if closed, its surviving parent or original
accounts; never reopen a hold. Duplicate receipts, stale estimates and racing expiry cannot change
final figures. Quarantine conflicting evidence and alert; never issue an unsupported credit.

### 10.7.5 Consistency checks

An Oban worker compares, every hour, the sum of `usage` plus proven lease charges per account and period with
`budget_counters.settled` (including provisional charges). Compare `reserved` to unused holds
plus outstanding requests and lease exposure, counting nested allocations only once. Alert on drift with
`KumorenUsageCounterDrift`; rebuild from holds, reservations and usage under lock. Flag delayed
usage streams after 5 minutes and distinguish provisional charges on `18-quotas`.

## 10.8 Model gateway

The gateway consists of a Kumoren Gleam policy proxy in front of an isolated MIT-core LiteLLM
transport. Only the transport holds provider keys and can reach model endpoints. Only the policy
proxy can reach the transport; it is the sole public ingress to the gateway.

### 10.8.1 Mandatory in the company profile (B10)

1. In the company profile (`profile: company`, the default for Kubernetes installs) the gateway is
   mandatory. The values schema rejects `modelGateway.enabled: false`. The only allowed replacement is
   an **external transport** in place of LiteLLM. The Kumoren Gleam policy proxy remains mandatory,
   is the sole ingress and cannot be replaced; the pair implements the policy contract (token check,
   `mdl` enforcement, reservation before, settlement after, route headers) and passes the gateway
   conformance suite in
   [chapter 16](16-acceptance-and-release.md); it is configured as `modelGateway.external` and
   postflight runs the same suite against it. Restrict company external transport to a
   security-approved in-zone service identity and address allowlist, authenticated both ways;
   reject arbitrary URLs and redirects. Require postflight proof of the same ingress and endpoint
   egress restrictions there; missing evidence blocks admission. Test an outside URL and direct access.
2. There is **no bypass on failure**. If the gateway or the hub's reservation endpoint is
   unavailable, model requests fail (`503`) and turns end with a clear error; the runtime has no
   other model URL and no provider key. The runtime's only model setting is the gateway URL.
3. NetworkPolicies of the chart allow egress to model endpoints only from the approved transport. Agent
   pods and job pods reach the gateway, not the endpoints. Postflight proves this with a probe pod
   that tries an endpoint directly and must fail ([chapter 11](11-company-infrastructure.md#113-ports-and-permissions-matrix)).
4. Single-node mode keeps the gateway as a Compose service with the same policy proxy; the profile switch
   does not remove it.

### 10.8.2 The policy proxy

The proxy enforces the following stages on requests and responses, without loading third-party
callbacks into the Engine or relying on transport extensions:

| Proxy stage | Kumoren logic |
|---|---|
| authentication | verify turn or job token (JWKS from `GET /internal/v1/jwks`, long poll for early invalidation only; mandatory online §5.4.4); check `mdl`; reject other models; check token audience contains the model gateway |
| pre-call | bound cost, `usage:reserve`, clamp `max_tokens`, attach `request_id` |
| streaming iterator | count output tokens, detect breaks, enforce the per-turn fuse between chunks |
| completion or failure | `usage:settle` with status from 10.7.4; `audit:append` with the route |
| 429 handling | proven unbilled only: bounded wait with `Retry-After`; Kumoren sends `notice` via a separate runtime control event on the first retry, before any stream headers |

The proxy bounds the wait and emits notices; disable transport retries, automatic model routing
and fallback. Build offline (`LITELLM_OFFLINE_MODE=true`), provision a private transport master
key unavailable to agent or job pods and reject `litellm-enterprise` in the dependency graph.
The build fails if any LiteLLM `enterprise/` file is present. No separate spend database: usage
goes to the hub only ([ADR-0007](../adr/0007-model-gateway.md)).

### 10.8.3 Gateway failure modes

| Failure | Detection | Behaviour |
|---|---|---|
| Hub `usage:reserve` unreachable | timeout 2 s | request refused with `503`; no request goes upstream without a reservation |
| Hub `usage:settle` unreachable | timeout | the policy proxy buffers evidence best-effort locally and retries by `request_id`; the reservation sweeper charges `expired` after the TTL if the spool is lost |
| Gateway pod killed mid-stream | runtime sees the connection drop | runtime reports `stream_broken`; the reservation expires and is charged in full (10.7.4) |
| Endpoint slow | `timeout_first_byte_s`, `timeout_total_s` | `upstream_timeout`; settlement as 10.7.4 |
| Revoked principal | live hub check (§5.4.4) | deny even with valid JWT and disconnected poll; stop active delivery, preserve settlement |

## 10.9 Screen `18-quotas`

![Quotas and cost](mockups/18-quotas.png)

Role: team lead or team admin (per-person and per-model spend of the team), platform admin (all
teams, pools); a member sees only their own row. Actions: raise a person's limit, export CSV,
adjust team limits and pools up to the platform ceiling.

The top banner names a person whose limit is exhausted: "new turns blocked until 1 Jan or raise
limit"; settled plus reserved equals the limit. **Spend by person** shows reserved, settled, limit
and share. **Spend by team** shows reserved, settled, soft limit with the alert date, and hard limit
with "hard stop at the gateway blocks new model calls, not running turns" (10.7.2). **Pools** shows
CPU jobs (allocated of the concurrent vCPU quota), GPU hours of the period, and artifact storage.
**Spend by model** shows reserved, settled, tokens in and out, and share; the footnote states that
reserved funds cover open holds and pending requests. Failure releases only unused funds;
provisional charges remain at the maximum until verified.

API calls: `GET /api/v1/teams/{team_id}/usage?period=2026-12&group_by=person|model`,
`GET /api/v1/me/usage?period=…` (members), `PUT /api/v1/teams/{team_id}/members/{person_id}/limit`,
`PUT /api/v1/teams/{team_id}/budget`, `PUT /api/v1/teams/{team_id}/compute-quota`,
`GET /api/v1/teams/{team_id}/usage?period=…&format=csv`. Every `PUT` carries an operation key.

States: **loading** "Aggregating usage events for December…"; **empty** "No spend recorded for this
team in December"; **denied** `403` "only team leads see per-person spend; members see their own
row"; **error** "Usage stream delayed 9 min — reserved column may lag; provisional charges included";
**recovery** "Limit raised to $60 at 10:12; blocked turns resume on the next message" (a turn
refused with `quota_exhausted` is not retried automatically; the next message starts a new turn).

## 10.10 Compute plane: queue and executors

Heavy work runs as **jobs** on the compute plane ([ADR-0013](../adr/0013-control-and-compute-planes.md)).
The routing rule for the agent: GPU, more than the `terminal` container limit, or an expected
duration above two minutes → job. Shorter, light commands stay in the `terminal` container
([chapter 6](06-hermes-lifecycle.md)). Interactive GPU sessions and pull runners are out of v1
([chapter 1](01-scope.md)).

### 10.10.1 Queue

Oban OSS `compute_admit` and `compute_dispatch` are the durable queues. `hub.jobs` stores domain
state, not a second queue. Admission is a hub decision, not a scheduler's:

1. **Policy check**: image registry allowed for the team, grants allowed, egress list within the
   profile, required cost tags of the pool present, resources within per-job maxima.
2. **Budget**: verify the existing job slice for `limits.budget` (10.7.2).
3. **Pool capacity**: the job enters `queued`; the admission worker admits the job when the team's
   concurrent vCPU, memory and GPU usage plus the job fits the team quota **and** the pool has free
   capacity.
4. **Fair share**: among teams with queued jobs, the admission worker picks the team with the
   lowest ratio of current allocation to its weight (`compute.teamWeights`, default equal), then the
   highest priority class (`high`, `normal`, `low`), then the oldest job. Priority never preempts a
   running job in v1.
5. **Queue position** shown to the user is the rank of the job in its pool under the rule above,
   recomputed at every admission round (every 5 s and on every job end).

### 10.10.2 Executors

An executor is a module of the hub release that implements `create`, `observe`, `cancel`,
`collect` for one job.

| Executor | Mode | Job runs as | Isolation | Notes |
|---|---|---|---|---|
| `kubernetes` | company profile | one Kubernetes Job (`backoffLimit: 0`, `restartPolicy: Never`) named `kj-<job_id>-<attempt>` in the compute namespace | non-root, read-only root, capabilities dropped, seccomp `RuntimeDefault`, `runtimeClassName` from values, `automountServiceAccountToken: false`, default-deny egress via the egress proxy | retries are made by the hub, not by `backoffLimit`, so each attempt is visible; verify attempt under §10.14.1 even on `AlreadyExists` |
| `local` | single-node | rootless Podman container named `kj-<job_id>-<attempt>` | cgroup limits, GPUs through CDI, same file and network rules | same spec and artifact layout |

Kueue integration and further executors (`slurm`, `ssh`) are later; the job spec stays
executor-neutral.

## 10.11 Job spec `kumoren.dev/job/v1`

The agent submits jobs through the `compute` tools (`job.submit`, `job.status`, `job.logs`,
`job.cancel`). Unknown fields are rejected at submit (strict schema,
[chapter 4](04-planes-and-contracts.md#410-versioning-and-compatibility)).

| Field | Type | Required | Rules |
|---|---|---|---|
| `apiVersion` | `kumoren.dev/job/v1` | yes | exact |
| `name` | string ≤ 63 | yes | human label shown in `11-job` |
| `image` | string | yes | from a registry allowed for the team; a tag is resolved by the hub to a digest at submit and the digest is pinned in the stored spec; the UI shows both |
| `command`, `args` | list of strings | yes / no | no shell unless the image provides one and the command calls it |
| `env` | map string→string | no | no secrets: values are scanned at submit with the outbound secret scan; a match refuses the job (`invalid_request`, `details.field: env.X`) |
| `inputs.workspace` | `snap:sha256:…` | no | a committed `job_input` generation ([chapter 6](06-hermes-lifecycle.md#665-durability-promises)); never a live directory |
| `inputs.git` | `{repo, commit}` | no | full commit hash; fetched through the egress proxy with a job grant |
| `inputs.artifacts` | list of `sha256:…` | no | artifacts the principal may read |
| `inputs.datasets` | list of URIs | no | exact object keys (or source URIs resolved by the hub to one GET per object); never a prefix grant |
| `outputs` | list of paths | no | collected after the run (10.13) |
| `resources` | `{cpu, memory, gpu: {count, class}, disk}` | yes | within the pool maxima; GPU class must exist in the pool |
| `limits.deadline` | duration | no | §10.12; `compute.maxDeadline` may not exceed the §5.4.4 job token ceiling |
| `limits.queueTimeout` | duration | no | queue expiry follows §10.12 and §10.14.5, never immediate release |
| `limits.retries` | 0–3 | no | default 0; retries only on infrastructure failure (node lost, eviction, image pull timeout), never on non-zero exit |
| `limits.budget` | money | yes | compute plus model calls of the job; must fit the allocation under §10.7.2 |
| `grants` | list of grant names | no | e.g. `hub:object/team-data/2026/q3.csv:read` (one object), `model-gateway`, `mcp:tickets.read`; names, never values |
| `egress` | list of host names | no | must be a subset of the agent profile's job egress list |
| `queue` | string | no | pool name, default `default` |
| `priority` | `low`, `normal`, `high` | no | `high` needs `compute.priority.high` permission |
| `cost_tags` | map | conditional | required keys set by the pool policy (e.g. a GPU pool requires `cost_center`) |
| `wait` | `checkpoint`, `inline` | no | default `checkpoint`; `inline` only if `limits.deadline` ≤ 60 s |
| `idempotency_key` | `opk_…` | yes | the operation key assigned by Engine for a step or Hub for an occurrence ([4.13](04-planes-and-contracts.md#413-operation-keys)) |

The **request hash** of a job is SHA-256 of the canonical JSON of the spec as submitted, excluding
`idempotency_key` and before tag resolution, so that a retry after a moved tag still matches.

### 10.11.1 Source secrets versus job tokens

Two things are often confused; the difference is binding:

- **Source secrets** (provider keys, database passwords, OAuth refresh tokens, object store root
  keys) are forbidden in a job: not in `env`, not in inputs, not in the image. The secret scan at
  submit and the artifact scan at collect enforce this.
- **Job tokens** are minted by the hub for the current attempt at dispatch under [§5.4.4](05-identity-and-security.md#544-authority-lifetimes) for the grants the spec names: a model gateway
  token referencing the job sublimit, an MCP token for named tools, and **no object store
  credential**. Only the hub uses S3. Issue short-lived authenticated hub handles bound to one
  method and exact object per input, declared output or log chunk. There is no bucket or prefix
  grant, listing, delete, storage URL or redirect. All input and artifact reads
  go through the authenticated hub download gate with a narrow `job:<job_id>` identity bound to the
  job, principal, purpose and object version ([chapter 8](08-memory-and-knowledge.md#811-export),
  [chapter 11](11-company-infrastructure.md#118-object-storage)). Tokens require live checks,
  are mounted as files under `/var/run/kumoren/grants/`, are revoked when the job ends, and are
  never written to the spec, logs or artifacts. The job acts as `job:<job_id>` on behalf of the
  agent's principal and is audited as such.

## 10.12 Job lifecycle and timeouts

| State | Entered when | Next |
|---|---|---|
| `submitted` | job row committed (10.14) | `queued`, `rejected`, `cancelling` |
| `rejected` | policy, budget or schema check failed at admission | terminal |
| `queued` | admitted to the pool queue | `starting`, `cancelling` |
| `starting` | executor verified the Job or container | `running`, `retrying` (image pull or scheduling timeout with retries left and a safe restart), `failed` only after confirmed termination when retries are exhausted or unsafe, `cancelling` |
| `running` | container started | `succeeded`, `failed`, `deadline_exceeded`, `budget_exceeded`, `cancelling`, `retrying` |
| `retrying` | infrastructure failure, safe restart established and retries left | `starting`, `cancelling` |
| `cancelling` | durable stop intent (including expiry) | confirmed stop with recorded reason or real finish (§10.14.5) |
| `succeeded`, `failed`, `deadline_exceeded`, `budget_exceeded`, `expired_in_queue`, `cancelled` | outcome recorded | terminal |

| Timer | Default | Bound | On expiry |
|---|---|---|---|
| `terminal` command (for comparison) | 120 s | 10 min | command killed ([chapter 6](06-hermes-lifecycle.md)) |
| Inline wait | requested job duration from submit | 60 s | the runtime converts the wait into a `pending_job` checkpoint (10.14.3) |
| Queue timeout | 6 h | 7 days | fence and stop (§10.14.5), then `expired_in_queue`; settle §10.7 |
| Start timeout (pull and schedule) | 10 min | 30 min | `retrying` with `start_timeout` only after verified safe stop; otherwise `cancelling` until evidence, then `failed` absent a real finish |
| Job deadline | 1 h | `compute.maxDeadline` | SIGTERM, 30 s grace, SIGKILL; `deadline_exceeded`; outputs collected if present |
| Cancel grace | 30 s | 120 s | SIGKILL |
| Checkpoint deadline | queue timeout + job deadline + 10 min | — | select checkpoint `expired`, request stop (10.14.4) |
| Turn timeout | 15 min of model and tool time | — | only inline wait suspends this clock ([4.6](04-planes-and-contracts.md#46-turn-lifecycle)) |
| Log chunk upload | every 5 s or 256 KiB | — | — |
| Executor resync | every 60 s | — | lists `kj-*` objects and reconciles states (10.14.6) |

Start the job deadline at first dispatch intent; queue expiry competes until `starting`.
Never reset on retry. Timeout, budget stop and queue expiry use §10.14.5 before terminal release.
`limits.retries` limits executor restarts, not gateway sends or Oban deliveries. Before restarting,
fence the previous executor, revoke its tokens, verify the pinned input and image, and reconcile
outstanding operations. Require evidence that restarting cannot duplicate a completed or unknown
effect; otherwise stop and report the unresolved operation. Never auto-retry an unsafe workload
merely because its node disappeared. All subsequent mutations pass §4.14 independently.

## 10.13 Artifacts and logs

Everything a job produces goes to the object store under `jobs/<job_id>/`:

| Path | Contents | Retention |
|---|---|---|
| `logs/<attempt>/<seq>.log.zst` | stdout and stderr chunks, streamed live | `compute.logRetention` (default 30 days) |
| `artifacts/sha256/<digest>` | each collected output, content-addressed | `compute.artifactRetention` (default 90 days); kept longer while a task, a memory proposal or a published page references it |
| `result.json` | `job_id`, attempt, exit code, outcome, resource usage, cost, artifact list `{path, digest, size, media_type}`, metrics the job wrote to `/var/run/kumoren/metrics.json` | as artifacts |

Rules:

- The sidecar streams each declared output and live log chunk to an authenticated hub endpoint
  for that exact object. The hub checks authority, size and digest before publication. No S3
  credential leaves the hub; a symlink pointing outside the output path is skipped and reported.
- A single artifact over `compute.maxArtifactBytes` (default 5 GiB) or a total over the pool
  storage quota fails collection with `payload_too_large`; the job outcome stays as it was and the
  result lists the missing outputs.
- Artifacts are scanned with the same secret scan; a hit quarantines the artifact (visible to the
  owner only, not passed to the model) and raises an audit event.
- Secret scanning also covers stdout and stderr chunks before they are written to object storage or
  sent on the live SSE stream, including across chunk boundaries. A hit redacts the chunk for every
  recipient and raises an audit event; `result.json` and metrics pass the same scan.
- The agent receives `result.json`, a log tail of at most 200 lines or 16 KB, and artifact
  references `artifact://<team>/<job_id>/<path>`. It never receives the whole log in its prompt; it
  can page logs with `job.logs`.
- A job never writes back into a live workspace. The agent applies results deliberately (unpack an
  artifact, apply a patch, read a report).
- **Verification receipt.** A verification receipt is a versioned declared artifact of a verifier
  job, not an extension of `result.json`: the job declares its path in `outputs` and the receipt
  is collected like any other output. The receipt schema (criterion, run and attempt, immutable
  input and plan digests, check definition, executor/toolchain and environment identity, issuer,
  timestamps, outcome, evidence refs) is pack data. The Hub stores and ACLs it and does not
  interpret it; it is returned only through the existing artifact checks. A cancelled or lost
  attempt may produce no receipt, and absence is never a pass: the pack verifier and the human
  reviewer treat missing, expired, untrusted or conflicting evidence as no evidence. Raw
  environment values are never written to the receipt — they are hashed, as in a comparable-input
  fingerprint. Check definitions and the resolved plan come only from the pinned trusted pack or
  project revision, delivered as declared artifact inputs, never from a path inside the candidate
  checkout; a receipt whose check-definition digest differs from the pinned plan no longer
  qualifies ([ADR-0039](../adr/0039-verification-reserve.md)).

## 10.14 Job ↔ checkpoint join (B07)

A fast job can finish before the turn that submitted it has written its checkpoint, a response can
be lost after the hub committed, and a finish event can arrive twice. The join guarantees that,
whatever the order, exactly one authorized resume for a live checkpoint, none for inline or
occurrence-only delivery. All join, sweeper, UI and test rules below inherit this guard:
serialize session Stop/revoke and continuation creation/start on the session generation before
locking the job. Stop/revoke advances that fence, cancels pending deliveries and stops already
started work; persist outcome and settlement regardless. Never recreate a suppressed delivery.
Race Stop with finish, expiry, failover and duplicate delivery on both sides of commit; no
post-fence starts and no effect on another session.

### 10.14.1 Invariants

Origins are a checked XOR: `turn_step(turn_id, step_seq, tool_call_id)` for runtime paths or
`schedule_occurrence(occurrence_id UNIQUE)` for direct jobs. For the latter, in §5.8's fenced
transaction materialize the pinned template with one fresh Hub `opk`, canonical request hash,
agent subject, operation, submitted job, occurrence result and Oban admission. Reject template keys.
No step, checkpoint, continuation, wake or card; write terminal outcome to occurrence history.
Recheck the grant at admission and dispatch; revoke before admission means no lease. Replay reads
the stored association, never remints. Test two dates and two distinct manual keys, each delivered
twice with lost ACK: four distinct keys/jobs, four charges on success. Roll back queue insert:
no partial association. The following runtime checkpoint instructions apply only to `turn_step`.
1. `(subject, operation_key)` is unique in `operations` and in `jobs`, where `subject` is the
   agent id (turn token `sub` or pinned schedule agent) as in [4.13](04-planes-and-contracts.md#413-operation-keys) and
   `operation_key` is the spec's `idempotency_key`. Each row stores the request hash. The same key
   with another hash is `409 operation_key_conflict` and an audit event.
2. The job row, its exclusive origin link (§10.14.1), the operation row and
   the Oban dispatch job are written **in one transaction** of the one hub database. Oban's tables
   live in schema `oban` of the same database as schema `hub`
   ([ADR-0027](../adr/0027-job-checkpoint-join-one-database.md)), so there is no state where a job
   exists without its dispatch or a dispatch exists without its job.
3. A job has at most one **outcome** row (`job_outcomes`, primary key `job_id`); the first terminal
   write wins and later writes are recorded as `late_event` in the audit only.
4. A continuation is a row in `continuations` with unique `checkpoint_id` and unique `job_id`,
   inserted together with its Oban delivery job (unique on `checkpoint_id`) in one transaction.
5. After any required account and hold locks (§10.7.1), both halves of the join take `SELECT … FOR UPDATE` on the job row before checkpoint, so the two transactions
   that could complete the pair are serialized.
6. Every transaction above starts with the epoch check of [4.12](04-planes-and-contracts.md#412-epoch-checked-mutations).

7. The Ecto SQL/Postgrex bridge runs parameterized SQL and `Oban.insert` in the same BEAM
   process inside one `Repo.transaction` (§4.11.4). An insert error rolls back the whole change.
   `Oban.Worker` passes versioned `Dynamic` arguments to a Gleam decoder returning `Result`.
   Reject invalid input, reload the locked domain row and check epoch, job state and attempt before
   advancing. A duplicate cannot recreate a job, hold or continuation. Bound transient retries;
   exhaustion alerts and triggers reconciliation, not a blind executor call. Hindsight is separate.
8. Submission deduplication does not authorize another effect. On a lost response first read the
   committed operation. Return an existing result without dispatch; if another dispatch is needed,
   apply §4.14, including fresh consent after spent `once` even on pre-send failover. Recheck a
   live session or managed grant and current policy online. Never rerun an unresolved unsafe effect.
9. Before external I/O persist `(job_id, attempt, spec_digest, input_generation, dispatch_nonce)`
   and claim a single create under the job lock. Pin image and effective spec, including immutable
   inputs (explicit absence if none). A delayed creator or duplicate pod must win an online,
   one-use start claim bound to the live attempt, object and workload UID before running user code.
   Verify trusted executor identity, namespace, nonce and actual spec before first UID binding by CAS;
   all observe, adopt, collect, stop and finish paths require that tuple and UID (container ID locally).
   Names are hints. On uncertain create, mismatch or disappearance fence and reconcile under §4.14;
   neither absence now nor `AlreadyExists` proves history. No blind recreate. Only §10.12 permits
   a new generation. Audit stale reports; reconcile real charges without accepting stale outputs.
10. Under the job lock serialize join, deadline, Stop, revocation and delivery. Record permanent
    suppression on session Stop, chain cancellation or revoked authority, even before outcome;
    fence pending deliveries and cancel active work. Preserve accounting. Only a live, unsuppressed
    checkpoint can select one delivery. An Oban message is a hint: recheck §5.6 outside SQL, then
    under lock validate versions, epochs, deadline decision, ACLs, generation and suppression;
    atomically claim by checkpoint and insert one mailbox turn with that unique key. On temporary
    failure defer the same claim; on permanent denial suppress. Recheck before wake, dispatch and
    disclosure. After lost ACK read the claim and turn, never enqueue a second invocation.
    Apply §6.7.2 consumption and §4.6 recovery. Sweeper and retries obey these same rules.

### 10.14.2 Submit with a checkpoint (default, `wait: checkpoint`)

1. Before submitting, the runtime commits `job_input` if workspace inputs are used (§6.6.5) and assigns `opk_…`.
2. The runtime calls `POST /v1/turns/{turn_id}/checkpoints` with `Idempotency-Key:
   <checkpoint_id>`, `kind: pending_job`, `operation_key`, `params_hash` = request hash, the job spec,
   `tool_call_id`, `pre_result_ref` and `continuation_marker`.
3. The hub, in one transaction: checks epoch, `Authorizer` and budget; inserts the operation
   (`authorized` → `dispatched` is internal here because the hub is the receiver); inserts the job row
   (`submitted`) with the step link and §10.7.2 allocation; inserts the checkpoint (`pending_job`, deadline per 10.12);
   inserts Oban `compute_admit` for the job; commits; returns `201` with `checkpoint_id` and `job_id`.
4. The runtime finishes the turn with `status: paused`.

The checkpoint and the job exist together or not at all, so on this path the finish can never
precede the checkpoint.

### 10.14.3 Inline wait converted to a checkpoint

With `wait: inline` the job is submitted through the `compute` MCP server
(`mutations:authorize`, then the same single transaction as above **without** a checkpoint, recording inline intent, step and wait expiry). The
runtime polls `job.status` for up to 60 s. Under the job lock, a terminal poll for the
originating step with no checkpoint selects `inline_selected` and stores an immutable outcome
reference bound to job, step and operation key. Selection is **not** proof of delivery. Ordinary
observers cannot select a delivery path. If the wait expires, the runtime requests a
`pending_job` checkpoint referencing the existing `job_id`. Now either half may come first:

| Order | Transaction that completes the pair | Effect |
|---|---|---|
| checkpoint first, then outcome | the outcome transaction locks the job row, finds the checkpoint, inserts the outcome and the continuation | one continuation |
| outcome first, then checkpoint | the checkpoint transaction locks the job row, finds the outcome, inserts the checkpoint and the continuation, and returns `201` with `state: resolved` | one continuation; the runtime still finishes as `paused` and the continuation arrives through `turns:next` |
| both at once | row lock serializes them; the second sees the first | one continuation |
| inline selected, then a checkpoint request arrives | under the same lock return `200 inline_result` with the stored outcome reference, not a checkpoint or `409` | repeatable inline delivery; no continuation |

A matching terminal poll repeats the same result. If checkpoint creation won first, even a late
poll reports the checkpoint path only. Retry a lost response with identical keys and hash; on
every replay or dereference recheck authority, source ACLs and fencing. Denial returns no result.
Engine commits the result into the durable turn transcript once by `(turn_id, step_seq,
tool_call_id, job_id)` before advancing. A delayed poll racing a replay cannot append twice.
Never resubmit to recover delivery. `checkpoint_conflict` requires a different actual checkpoint.

If the turn ends without a checkpoint while an inline job is still running (crash, Stop, turn
timeout), the hub cancels the job with reason `turn_ended`; if it had already finished, the outcome
remains in `11-job` and its authorized reference is recoverable by step. A recovery turn learns the job's state from the operations list of its
payload ([4.6](04-planes-and-contracts.md#46-turn-lifecycle)), never by resubmitting.

### 10.14.4 Finish

On verified terminal evidence lock as in §10.14.1, record one job outcome, settle per §10.7
and, for an eligible checkpoint, atomically insert its immutable resolution, continuation and
Oban notification. Deliver the bounded result under [§6.7.2](06-hermes-lifecycle.md#672-continuation-turn).

Use database time under lock, including on late finish before the timer runs. If still unresolved
at or past deadline, select `expired` **for the checkpoint only**, fence dispatch, persist stop
intent for any live job and enqueue cancellation in that transaction. Do not invoke public cancel
against a fabricated terminal outcome. Deliver that resolution once if eligible, reporting stop
pending until confirmed. Later actual job outcome and charges belong in job history only; never
replace the checkpoint result. A timely committed resolution survives delayed delivery.

### 10.14.5 Cancel versus finish

`POST /api/v1/jobs/{job_id}:cancel` (or `job.cancel` from the agent) locks the job row, sets
`cancel_requested_at` and moves a non-terminal job to `cancelling`, then asks the executor to stop
it. The outcome is decided by the first terminal write under the row lock:

| Case (payload only for an eligible, unresolved checkpoint) | Recorded outcome | Continuation payload |
|---|---|---|
| executor confirms the stop before any finish | `cancelled` for user cancel; timer/budget reason otherwise | recorded outcome and initiator; partial logs, no artifacts unless already collected |
| job finished (success or failure) before the stop took effect | the real outcome with `cancel_requested: true` | the real result and the note "finished before cancel took effect"; artifacts kept |
| cancel requested on a job already terminal | unchanged; the API returns `409` with the stored outcome | — |
| cancel of a queued job with proven non-dispatch after fencing | `cancelled` without executor call | as the first row |

If the row is `queued` but an attempt may already exist from a crash between create and
`starting`, cancel first fences the dispatch lease, checks the object and container, and stays
`cancelling` until a confirmed stop or proven non-start; it never records terminal `cancelled` while
an executor may still run. Keep the hold and exposure until stop is confirmed. Test a crash after
create before `starting`, cancel before resync, then thaw: no further effect and one terminal
outcome.

Job-only cancellation, unlike session Stop, resumes an eligible checkpoint once. A
revocation of the principal is different: it cancels the job, revokes its grants and **does not**
resume the conversation (the background start check refuses the continuation,
[chapter 5](05-identity-and-security.md#56-idpstatus-adapter-and-the-background-start-check)).

### 10.14.6 Sweeper

The Oban cron worker `compute_join_sweeper` runs every 60 s on the leader (epoch-checked) and
handles every unpaired half left by a crash:

| Finding | Action |
|---|---|
| outcome and unresolved `pending_job` checkpoint | apply §10.14.4 including deadline and suppression |
| `submitted` or `queued` without worker | alert `KumorenComputeOrphan`; reconcile dispatch intent first; resume admission only if never dispatched |
| missing or mismatched executor, orphan or stale object | quarantine, fence and reconcile §10.14.1; stop verified owned workloads only, retain exposure until evidence; no deletion by name |
| checkpoint past deadline without resolution | §10.14.4 |
| continuation undelivered for 10 min | retry notification only if eligible and unclaimed; recover claimed mailbox turn in place |
| `inline_selected` without transcript ACK | expose the same reference to authorized step recovery (§10.14.3), never a continuation |
| inline wait expired, no decision | notify live runtime to convert; for terminal turn cancel unfinished job or retain finished reference (§10.14.3), never invent a checkpoint |

### 10.14.7 Crash points

| Crash or loss at | State in the database | Result |
|---|---|---|
| before the submit transaction commits | nothing | the runtime retries with the same `checkpoint_id` and `opk`; one job |
| after commit, response lost | job, checkpoint, Oban job | retry returns the stored `201`; if the pod died, the reaper sees a committed checkpoint for the turn's last step and treats the turn as `paused`, not `lost` |
| hub leader dies after commit | rows committed | the new leader's Oban dispatches admission; no double submit (durable dispatch intent) |
| executor created the Kubernetes Job, hub died before recording `starting` | job `queued` | verify §10.14.1 before adoption; expiry fences first |
| job finished while the hub was down | no outcome | verify attempt and outcome, deliver only if eligible |
| executor reports the finish twice | one outcome | the second insert does nothing; no second continuation |
| continuation delivered twice | one continuation row | one mailbox claim; duplicate consumption returns `already_resumed` |

### 10.14.8 Tests

Unless varied, use a live checkpoint, unchanged authority and no Stop.

1. **Drop after submit before ACK**: a fault proxy drops the `201` of the checkpoint call; the
   runtime retries; exactly one job row, one Kubernetes Job and one continuation exist.
2. **Pod killed after submit before ACK**: same as 1 with the pod deleted; the turn ends `paused`;
   the conversation resumes once when the job finishes.
3. **Duplicate finish**: the executor emits the terminal event twice and the sweeper runs in between;
   one outcome, one continuation, one settlement.
4. **Inline**: set a 60 s job deadline, delay dispatch in queue so the inline wait elapses
   before that deadline. Race conversion and terminal poll 1,000 times: checkpoint wins → one
   continuation; inline wins → zero. Kill after selection, lose poll ACK, replay: one step result.
5. **Cancel versus finish**: cancel issued at random offsets around the job's natural end, 1,000
   runs; each run records exactly one outcome and resumes once; the payload matches the outcome.
6. **Hub failover during the join**: the leader is killed between the outcome insert and the
   continuation delivery; the new leader delivers once; no `stale_epoch` write is committed.
7. **Key conflict**: the same `opk` with a changed `command` returns `operation_key_conflict` and an
   audit event; no job is created.
8. **Checkpoint deadline**: delay stop confirmation beyond the checkpoint deadline. One checkpoint
   `expired`, no fictitious job outcome or refund. Separately crash after create before `starting`,
   expire queue, attempt competing spend and thaw: fence, prove stop and settle before reuse.
9. Lose create ACK, swap or delete the object, then evict and retry only after verified safe stop.
   Reject old UID, stale finish and old artifacts. No duplicate execution or charge.
10. Delay delivery over 10 min and race both workers: one mailbox turn. Repeat after Stop and
    revocation, including before finish and after claim: zero new invocations, accounting intact.

These run in CI against a real PostgreSQL and a kind cluster, and in the queue checks of
[chapter 14](14-performance-and-quality.md); the acceptance threshold is zero lost and zero
duplicated continuations.

## 10.15 Screen `11-job`

![Compute job](mockups/11-job.png)

Role: member who owns the agent that submitted the job; team admins see jobs of their team's agents
in summary form (no logs). Actions: cancel the job, open logs in the object store, open the
artifact when ready, go back to the conversation.

The header shows the job name, state, queue position ("3 of 7 · estimated start 09:44"),
resources (vCPU, memory, GPU), submitter (agent and tool call), runtime versions, cost so far
against the job budget, and progress if the job writes metrics. The **log tail** streams the last
lines. The **checkpoint** panel states that the conversation resumes only for an eligible checkpoint when the job
finishes (`pending_job`), that the agent is parked and not spending tokens, and that the turn
deadline excludes the job duration. The **result artifact** panel shows the target
`artifact://…/<job_id>/`, format and retention, and "Not ready yet — written on success". The
**job spec** panel shows `kumoren.dev/job/v1`, the image as submitted (tag) with its pinned digest,
and the retry policy ("1 retry on node failure").

API calls: `GET /api/v1/jobs/{job_id}`, `GET /api/v1/jobs/{job_id}/logs?after={seq}`,
`POST /api/v1/jobs/{job_id}:cancel` (operation key required), `GET /api/v1/jobs/{job_id}/artifacts`,
`GET /api/v1/jobs?agent_id={id}`; live updates through the UI event socket (topic `job:{id}`, [chapter 17](17-web-ui.md#175-event-stream)).

States: **loading** "Fetching queue position and log tail…"; **empty** "No jobs submitted — ask your
agent to run something on compute"; **denied** "GPU pool requires a finance-ops tag; this job
requested L4 without a cost tag" (admission refusal for a missing `cost_tags` key, state `rejected`);
**error** "Runner lost — retry 1 of 1 scheduled" (infrastructure failure, state `retrying`; the retry
is a fresh run from the same inputs, and any skipping of finished work is the job's own logic);
**recovery** "Job completed at 09:47; agent woke and resumed the conversation automatically" (the
continuation of 10.14.4). Another member opening the URL gets `403`.

## 10.16 API summary

| Method and path | `Authorizer` action | Purpose |
|---|---|---|
| `GET /api/v1/jobs?agent_id=&state=` | `job.read` | list jobs |
| `GET /api/v1/jobs/{job_id}` | `job.read` | job, queue position, cost, outcome |
| `GET /api/v1/jobs/{job_id}/logs?after=` | `job.logs` | log chunks |
| `GET /api/v1/jobs/{job_id}/artifacts` | `job.read` | artifact list with caller-bound hub handles (5 min); chapter 8 checks on every read |
| `POST /api/v1/jobs/{job_id}:cancel` | `job.cancel` | cancel (10.14.5) |
| `GET /api/v1/teams/{team_id}/compute` | `quota.read` | pool usage and queue |
| `PUT /api/v1/teams/{team_id}/compute-quota` | `quota.manage` | team compute quota within the platform ceiling |
| `compute` MCP tools `job.submit`, `job.status`, `job.logs`, `job.cancel` | `job.submit`, `job.read`, `job.logs`, `job.cancel` | agent side; `job.submit` with `wait: checkpoint` goes through the checkpoint call (10.14.2) |

Error codes used by this chapter are those of [4.9](04-planes-and-contracts.md#49-error-catalogue)
including `model_not_selected`
(409), `model_not_allowed` (403, already used by [chapter 7](07-team-agents-and-tasks.md)),
`model_unavailable` (409), `verification_reserve` (429, protected verification reserve only
remains, §10.7.2) and `budget_exceeded` (job outcome, not an HTTP error).

## 10.17 Failure modes

| Failure | Detection | Effect | Recovery |
|---|---|---|---|
| Model endpoint down | health probe, real errors | turns using it fail with `upstream_error`; nothing reroutes | user switches model or waits; admin alert |
| Provider rate limit | `429` | proven unbilled: bounded wait; otherwise stop and retain maximum | review cost before a new request |
| Gateway down | readiness, `503` | no model calls at all | restart; no bypass exists |
| Hub reservation unavailable | gateway timeout | model calls refused | hub failover ([4.11](04-planes-and-contracts.md#411-hub-leadership-and-sessions)) |
| Budget counter hot spot | lock wait metric | slower reservations | counters per person and team are separate rows; measured in chapter 14 |
| Compute pool full | queue length | jobs wait; position shown | team admin or platform admin adjusts quota; queue timeout bounds the wait |
| Executor lost a job | resync | fence and reconcile before retry or terminal failure | sweeper (10.14.6) |
| Object store unavailable at collect | upload error | outcome recorded, artifacts missing, collect retried for 30 min | if still failing, result lists missing outputs |

## 10.18 Acceptance

1. A new conversation has no model; posting a message returns `model_not_selected` and no request
   reaches the gateway (gateway access log empty for that conversation).
2. No configuration value, migration or seed creates a default model; a grep of the chart values and
   seeds finds none.
3. A request with a `model` other than the token's `mdl` is refused by the gateway with
   `model_not_allowed`.
4. A compatible endpoint whose model lacks tool calling is shown as incompatible and cannot be
   selected for a conversation; no other model is chosen silently (review §3 check).
5. Switching a model during a running turn leaves the running turn on the old model; the next turn
   uses the new one; the switch is an audit event.
6. With the team at its hard limit, a new turn is refused with `quota_exhausted`; a turn already
   running completes within its hold; settled + reserved never exceeds the limit in a 1-hour load
   test with 100 concurrent agents.
7. Proven non-billable `429` for 30 s results in one `notice` `model_busy`, one settlement and no duplicate
   charge; proven unbilled `429` beyond the default wait ends with `model_busy` and settled cost 0.
8. Cut a stream after 500 output tokens and separately press Stop while generation continues.
   Observed counts never reduce the charge without final evidence. No automatic resend.
9. Killing the gateway mid-stream leaves a reservation that the sweeper settles as `expired` at the
   reserved amount; a verified late receipt replaces it with the actual numbers.
10. A delegated chain A→B→C settles all rows to the root payer with `chain_id` and `depth`; the
    chain total never exceeds `max_cost`.
11. Agent pods and job pods cannot open a TCP connection to a model endpoint (postflight probe).
12. The model gateway image contains no file from LiteLLM's `enterprise/` directory.
13. All tests of 10.14.8 pass with zero lost and zero duplicated continuations.
14. A job with a secret in `env` is refused; a job token never appears in logs, `result.json` or
    artifacts (scan of 100 test jobs).
15. Every usage row has `request_id`, `model_requested`, `model_actual`, route, payer and status.
16. A job holds no bucket or prefix credential. Its authenticated hub handles work only for one declared object key and
    one method; they cannot list, delete or read another key, and a protected input read without the
    authenticated hub gate is refused for the narrow `job:<job_id>` identity.
17. A sidecar upload outside the declared output paths is refused and reported; each output and log
    chunk uses its own authenticated exact-object hub PUT handle.
18. Give a fake provider a one-request budget. Charge the maximum and return `504` before any
    bytes arrive. Attempt retry and fallback: one upstream request total. Repeat with an ambiguous
    `429`, lost settlement and hold closure. Race expiry with a lower verified receipt, duplicate
    it after rollover and replay the estimate: one adjustment in the original period, none in the
    new one. Proven non-dispatch releases the full amount. Reject an unbounded tariff before I/O.
19. A root with a planned verifier keeps its reserve after implementation exhausts the remaining
    funds: an implementation slice blocked only by the protected minimum is refused before
    dispatch with `verification_reserve` and the verifier still fits. An implementation job
    tagged `purpose: verification` whose resolved image digest or agent principal differs from
    the binding is an ordinary slice and gets `verification_reserve` when blocked only by the
    protected minimum; a verifier that exhausts reserve and ordinary funds gets
    `quota_exhausted`. No root without a planned verifier has a reserve line.
20. A verifier job fails on an infrastructure failure and retries: the reserve survives the
    failed attempt and the retry still fits; only root close or an audited release by the run
    owner returns it. Pause → continuation keeps the reserve; replay of root or job submit
    returns the same lines; preview computes the reserve and opens no hold.
21. The candidate changes a check definition: a receipt whose check-definition digest differs
    from the pinned plan no longer qualifies, and check definitions and the resolved plan are
    never read from the candidate checkout. A missing, cancelled or lost-attempt receipt is not a
    pass; raw environment values appear only hashed; the receipt is returned through artifact
    ACLs without Hub interpretation.

## 10.19 Decision records

Created:

- [ADR-0027: Job/checkpoint join, hub and Oban in one database](../adr/0027-job-checkpoint-join-one-database.md) — closes B07.
- [ADR-0030: Model endpoints, mandatory gateway, no default model](../adr/0030-model-endpoints-gateway-no-default.md) — closes B10.
- [ADR-0039: Protected verification reserve on the hold tree](../adr/0039-verification-reserve.md) — Software Factory pack agreement (#2).

Used: [ADR-0007](../adr/0007-model-gateway.md), [ADR-0013](../adr/0013-control-and-compute-planes.md),
[ADR-0019](../adr/0019-review-items-and-v1-guards.md), [ADR-0021](../adr/0021-fully-open-source.md),
[ADR-0023](../adr/0023-synchronous-delegation-v1.md),
[ADR-0026](../adr/0026-hub-leadership-sessions-epoch.md),
[ADR-0028](../adr/0028-workspace-snapshots-two-archives.md).
