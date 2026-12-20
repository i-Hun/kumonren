# Kumoren architecture

Status: design draft, December 2026. Nothing here is implemented yet.
Decisions are recorded in [`docs/adr/`](adr/README.md); the diagram is
[`docs/architecture.html`](architecture.html) (interactive; static copy below,
source `architecture.archify.json`).

![Kumoren modules and boundaries](architecture.svg)

Kumoren is an open-source platform that gives every employee of a company a
personal AI agent with memory, plus shared team agents, on the company's own
infrastructure. The agent runtime is [Hermes Agent](https://github.com/NousResearch/hermes-agent)
(MIT), used as an upstream dependency, not as a hard fork.

The design targets three goals, in this order:

1. **Scale on a cluster.** One install script puts the whole platform into an
   existing Kubernetes cluster and serves ~1,000 users without one always-on
   pod per user.
2. **Run on one machine.** The same code and images run on a single host
   (`docker compose`) for trials, small teams and development.
3. **Be enterprise-grade by construction.** SSO, delegated access for agents,
   audit, metrics, traces and evals are part of the core, not add-ons.

Every major element is a module behind an explicit interface, so it can be
replaced by another implementation or switched off.

---

## 1. System elements

```
 channels ──► hub (control plane, Gleam/BEAM) ──► agent runtime pool (Hermes, Python)
 web, chat    sessions, access, skills,             │        │         │
 messengers   scheduler, quotas, audit              ▼        ▼         ▼
                                                 model     MCP hub   code sandbox
                                                 gateway   (tools)   (on demand)
                     state: PostgreSQL + object store   telemetry: OpenTelemetry
```

### 1.1 Hub (control plane)

The hub is the only stateful brain of the platform. It is a BEAM application
written in Gleam (see [ADR-0002](adr/0002-language-gleam-on-beam.md)).

- **Session actors.** One lightweight BEAM process per *active* user or team
  agent. It owns that agent's mailbox: messages from the web UI, messengers and
  scheduled jobs are queued and executed one turn at a time. This removes the
  classic lost-update race where a scheduled job and a live message both read
  and rewrite the agent's memory. The actor hibernates after inactivity; its
  state lives in PostgreSQL, so a restart only costs a reload.
- **Single owner per agent across hub replicas.** A row-level lease in
  PostgreSQL (`agent_lease(agent_id, node, epoch, expires_at)`) decides which
  hub replica hosts a session actor. The `epoch` is a fencing token: it grows on
  every takeover, is carried in turn tokens, and every write (memory patch,
  tool call, turn result) with a stale epoch is rejected, so a paused replica
  cannot run the same turn twice. Messages that arrive at another replica go
  to a per-agent inbox table and wake the owner with `LISTEN/NOTIFY`. No
  distributed Erlang clustering is required.
- **Scheduler.** Scheduled agent jobs and background work run from a
  PostgreSQL queue (`SELECT … FOR UPDATE SKIP LOCKED`). Nothing keeps a pod
  awake at night to run a cron.
- **Registry and lifecycle.** Users, teams, agent profiles, versions,
  enrollment, export and deletion of a user are single hub operations keyed by
  the stable identity `(issuer, subject)`, never by login name.
- **Rollout of runtime versions.** The hub knows which runtime image and
  protocol version every turn used, can route cohorts to a canary pool and
  roll back without a GitOps round-trip.
- **Admin API and UI backend.** Everything an admin does in the UI is an API
  call to the hub; the API is the product surface for automation.

### 1.2 Agent runtime (Hermes core)

A pool of stateless Python workers. Each worker imports Hermes as a library
through a thin adapter package, `kumoren-runtime`:

- storage adapter: sessions, memory files and skills are read and written via
  the hub internal API, not via local files;
- model adapter: all model calls go to the model gateway;
- tool adapter: built-in dangerous tools (shell, code, browser) are executed in
  the sandbox; external tools are MCP calls through the MCP hub.

A worker runs one turn of one agent at a time per async task (4–5 concurrent
turns per process are typical because a turn mostly waits on the model). The
worker keeps a per-turn scratch directory that is synced to the object store
at turn boundaries through presigned URLs issued by the hub, and wiped
afterwards; workers hold no storage credentials of their own.

The Gleam ↔ Python boundary is described in section 6.

### 1.3 Skills hub

A versioned registry of `SKILL.md` bundles with three levels:
**platform → team → personal**. A lower level can add skills and override by
name; a platform admin can pin or forbid skills.

- Storage: metadata and versions in PostgreSQL, bundle files in the object
  store, addressed by SHA-256 digest; workers cache bundles by digest.
- A skill can declare the MCP servers/tools it needs and ship an `evals/`
  folder (section 9). Publishing a new version of a shared skill runs its evals
  as a gate.
- Later: review/approval workflow for shared skills, signed bundles, OCI
  distribution for air-gapped registries.

### 1.4 MCP hub (tools)

One gateway in front of all MCP servers, internal and external.

- Data plane: [agentgateway](https://github.com/agentgateway/agentgateway)
  (Rust, Apache-2.0): MCP protocol handling, OAuth validation, per-tool policy
  on `tools/list` and `tools/call`, OpenTelemetry.
- Our code: server catalog, **credential vault** (the only place where
  personal and team credentials for tools live), tool profiles, approval gates
  for mutating tools, usage statistics.
- Context control is a protocol, not a prompt: `search → describe → call`.
  Search returns compact hits; full JSON schemas come only from `describe`.
  Each agent gets a curated default profile (tens of tools, not hundreds);
  destructive tools are hidden until a profile or policy enables them.
- External MCP clients (IDEs, coding agents) connect by URL: the MCP hub is an
  OAuth 2.1 authorization server with dynamic client registration on top of
  the company IdP, so "paste link → sign in → it works".

### 1.5 Access layer

Identity, authorization and delegation; see section 7 and
[ADR-0005](adr/0005-access-layer-and-policy-engine.md).

### 1.6 Memory

The agent's long-term memory (Hermes `MEMORY.md`/`USER.md` style records,
session history, full-text and optional vector search) in the shared
PostgreSQL with row-level security by owner. The server decides which memory a
request may touch; a client never chooses a memory bank by id.

Interface `MemoryStore` (read snapshot, apply patch with base version, search,
export, delete). Alternative implementations (an external memory service) plug
in behind the same interface.

### 1.7 Model gateway

One OpenAI-compatible endpoint for all models: in-house (vLLM/SGLang) and
external providers.

- v1 implementation: LiteLLM proxy (MIT core only; nothing from its
  enterprise directory), run without its own spend database. A small Kumoren
  auth hook in front of it verifies the turn token and checks the quota; usage
  is reported to the hub by callback. Whether LiteLLM's custom-auth hook is
  available in the MIT core is checked in the first spike; if not, the hook is
  a tiny proxy of our own in front of LiteLLM.
- Per user/team budgets, per-model allow-lists, bring-your-own-key.
- The **actual** model that served each response is recorded and returned to
  the runtime; fallback to another model is an explicit policy that is visible
  in the trace and charged to the quota, never silent.
- Model availability is probed, not trusted from `/models` listings.
- Sensitive teams or skills can be pinned to local models only.

### 1.8 Code sandbox

Shell, code execution and headless browser run in short-lived sandboxes, not
inside the agent worker and not in every agent's image.

- Cluster: hardened unprivileged pods (non-root, read-only root FS, all
  capabilities dropped, seccomp `RuntimeDefault`, deadline, ephemeral storage),
  default-deny egress through an egress proxy with a domain allow-list. If the
  cluster already offers gVisor or Kata, a Helm value sets `runtimeClassName`.
- Single node: the same image as a rootless container on an internal network
  with the same egress proxy; `runsc` if installed.
- No warm pools in v1: peak concurrency is tens of sandboxes, and idle warm
  capacity is exactly the RAM waste the design avoids.

### 1.9 Channels

Web UI, plus chat adapters (one messenger first: whatever the first design
partner uses). Adapters normalize events into hub messages; they hold no
state.

### 1.10 Personal and team environments

An *environment* is a record in the hub, not a set of Kubernetes objects:

| | Personal | Team |
|---|---|---|
| Owner | one user `(iss, sub)` | a team, managed by team admins |
| Agent identity | personal agent of the user | team agent (service principal) |
| Skills | platform + team(s) + personal | platform + team |
| Tools | user's own grants + team tools | team credentials only |
| Memory | private to the user | shared by team members by policy |
| Budget | per-user quota inside team budget | team budget |

Creating a team means inserting rows (profile, skills, MCP profile, model
policy, budget). No new namespace, Service, secret path or ticket.

### 1.11 Observability and quality

OpenTelemetry in every component, separate audit stream, evals as part of the
release process. Sections 8 and 9.

---

## 2. Modules and interfaces

Every element is a module with an explicit interface. "Off" means the platform
still starts and works with reduced capability.

| Module | Interface (contract) | Default implementation | Replaceable by | When switched off |
|---|---|---|---|---|
| Hub core | REST/JSON admin API, internal turn API, usage events API | Gleam on BEAM | — (the core) | — |
| Access | OIDC login; `Authorizer.check(principal, action, resource, context)`; turn tokens (JWT) | built-in OIDC client + Postgres RBAC | Cedar engine (EE), external IdP broker | — (required) |
| Agent runtime | `POST /v1/turns` + event stream (sec. 6) | Hermes via `kumoren-runtime` | another runtime implementing the same contract | — (required) |
| Skills hub | `resolve(agent) → [bundle digest]`, bundle fetch by digest | Postgres + object store | Git/OCI source | agents use only built-in skills |
| MCP hub | MCP Streamable HTTP; `search/describe/call`; credential API | agentgateway + our catalog/vault | any MCP gateway honoring turn tokens | only built-in tools |
| Memory | `MemoryStore` (snapshot, patch-with-version, search, export, delete) | Postgres + RLS (+ pgvector later) | external memory service | stateless agents (session only) |
| Model gateway | OpenAI-compatible HTTP + usage events to the hub | LiteLLM (MIT core) + Kumoren auth/quota hook | Envoy-based AI gateway, own thin proxy | runtime calls one configured endpoint directly, no quotas |
| Sandbox | `SandboxDriver.run(spec) → result stream` | k8s pod / docker container | gVisor/Kata via RuntimeClass, external sandbox service | shell/code/browser tools disabled |
| Observability | OTLP export, JSON logs on stdout, audit events | OTel SDKs + optional bundled collector | any OTLP backend | no export; usage and audit tables remain |
| Evals | eval dataset format, `run(suite, target) → report` | Python runner in the runtime image | external eval tool via OTLP/SDK | publish gates disabled |
| Channels | `Channel` adapter (inbound event → hub message, outbound render) | web UI + one messenger | more adapters | web UI only |
| Object store | `ObjectStore` (put/get/list by key) | S3 API | filesystem driver (single node) | — (required) |

Rules that keep modules honest:

- Modules talk only through these interfaces; no shared tables across
  modules. Gateways report usage and audit events to the hub API; the hub is
  the only writer of the `usage` and `audit_events` tables.
- Each module has its own OpenTelemetry service name and its own health check.
- Each module can be versioned and upgraded independently within the
  compatibility window of its contract (N and N-1).

---

## 3. Two deployment modes from one code base

Same images, same database schema and migrations, same API. The differences
are drivers (sandbox, object store, secret source) and operational defaults
(telemetry, HA, upgrade procedure).

| Aspect | Cluster mode (Kubernetes) | Single-node mode |
|---|---|---|
| Install | `kumoren install` → preflight + umbrella Helm chart | `kumoren up` → `docker compose` (or all-in-one image for a trial) |
| Hub | 2+ replicas, agent lease in Postgres | 1 instance |
| Runtime | worker Deployment; the hub scales it by pending turns through `deployments/scale` in its namespace-scoped Role (4–20 replicas); KEDA optional | 1–2 worker containers |
| Isolation of code execution | sandbox pods, NetworkPolicy default-deny + egress proxy, optional gVisor/Kata | a separate sandbox runner with rootless Podman starts containers on an internal network + egress proxy, optional `runsc`; the hub never gets the Docker socket |
| Isolation of data | Postgres RLS by owner; optional DB per team (EE) | Postgres RLS by owner |
| Database | external HA PostgreSQL (recommended) or bundled CloudNativePG | bundled PostgreSQL in a container/volume |
| Object store | customer S3-compatible storage (recommended) or bundled S3 server | filesystem driver on a local volume |
| Secrets | Kubernetes Secrets or external secret store, master key from KMS/secret | file/env master key |
| Telemetry | OTLP to the customer's backend; optional bundled collector + ClickHouse (EE) | JSON logs on stdout, usage/audit tables, optional OTLP |
| HA / upgrades | rolling upgrade, canary runtime pool, drain | stop → migrate → start |
| Practical scale | ~1,000 users per install (tested target), more by scaling Postgres | ~50–100 users, limited by one host's CPU/RAM/IOPS |

Why not SQLite or "one static binary" for single-node:

- SQLite would mean two SQL dialects, two migration paths and write-lock
  contention once tens of users stream turns at the same time. The
  single-node mode is supposed to be the same product, so it uses PostgreSQL.
- The platform is a BEAM release plus a Python runtime plus off-the-shelf
  gateways; there is no honest way to make that one static binary. The
  equivalent user experience is one command (`kumoren up`) and, for a quick
  trial, one all-in-one container image that supervises the processes and an
  embedded PostgreSQL.

Divergence traps we design against: anything that would live in process memory
in single-node mode (rate limits, quotas, schedules, locks) lives in PostgreSQL
in both modes, so single-node does not hide cluster bugs.

---

## 4. Install into somebody else's cluster

One command: `kumoren install --values my-values.yaml`.

What it does:

1. **Preflight** (fails early with a readable report): Kubernetes version,
   StorageClass, namespace quota against the chosen size preset, presence of
   optional RuntimeClasses, DNS resolution and reachability of model endpoints
   and IdP by name, corporate CA bundle, every referenced secret has a value.
2. `helm upgrade --install` of the umbrella chart.
3. Waits for readiness that means something: database schema at the expected
   version, a test write to storage, a test call to the model gateway, the
   running image digest equal to the release.

What it installs (one namespace by default, optional second namespace for
sandboxes): hub, runtime workers, model gateway, MCP hub, egress proxy, web UI;
optionally PostgreSQL (CloudNativePG), an S3 server, an OTel collector.

What it asks from the cluster admin **once**: namespace(s), a service account
with a namespace-scoped Role (pods, jobs, secrets, configmaps, services,
`deployments/scale`), a resource quota. No CRDs and no ClusterRole in the core. After that, adding
users, teams, agents and tools never needs a cluster change.

Minimal clusters (without GPU nodes for local models):

| Size | Nodes | vCPU | RAM | Storage |
|---|---|---|---|---|
| Pilot (≤100 users) | 1–3 | 8–12 | 24–32 GB | 100 GB SSD |
| Production (~1,000 users) | 3+ | 24–32 | 64–96 GB | external HA Postgres + S3 |

Air-gapped: `kumoren bundle` packs the chart and all images; every subchart
honours a global image registry and pull secret; no runtime calls to the
internet (tokenizer caches bundled, telemetry off by default); the corporate CA
is **added** to the system trust store of every component, never replacing it.

---

## 5. Scale: 1,000 users

The numbers below are an estimate from typical async LLM worker profiles and
must be replaced by measurements in the first pilot.

**Load model.** 1,000 registered users; 35–45 % daily active (350–450);
10–30 turns per active user per day; a turn makes 3–8 model calls and spends
85–90 % of its time waiting for the model. Peak concurrency: 20–40 turns in
flight, plus 20–60 sandboxes at the busiest moments.

**Active vs sleeping agents.** A sleeping agent costs a few rows in PostgreSQL
and nothing else. An active agent costs a BEAM process in the hub (kilobytes)
and a share of a worker while a turn is running. Scale-to-zero is the default
state of every agent; there is nothing per user to scale.

| Component | Sizing for 1,000 users |
|---|---|
| Runtime workers | 10–12 processes × 0.5–0.8 GB RAM, 0.5–1 vCPU; autoscale 4–20 on queue depth → ~9–12 GB, 6–10 vCPU |
| Hub | 2 replicas × 1 vCPU, 1–2 GB |
| PostgreSQL + pooler | ~16 GB RAM; 50–70 GB of data per year (history, memory, indexes, audit) |
| Object store | 100–200 GB per year (uploads, artifacts, skill bundles) |
| Gateways (model, MCP, egress) | ~4–8 GB in total |
| Sandboxes | 12–16 GB of headroom for tens of concurrent short-lived pods |
| Whole cluster | 3 nodes × 8 vCPU / 32 GB |

For comparison, one always-on pod per user would need 400–800 GB of RAM just
to keep idle Python processes alive.

**Bottlenecks, in order:**

1. **Model throughput and time-to-first-token.** 20–40 concurrent turns ×
   3–8 calls each with long prompts. Mitigation: prefix/prompt caching for the
   shared system prompt and tool descriptions, small curated tool profiles,
   quotas.
2. **Database connections.** Every worker and sandbox talking to PostgreSQL
   directly would exhaust connections. Mitigation: workers do not talk to the
   database at all (they go through the hub API); the hub uses a pool; a
   transaction-mode pooler in front of PostgreSQL.
3. **Morning burst.** Hundreds of users start at 09:00. No pods are created per
   user, so there is no scheduling storm; workers scale on pending turns.
4. **Sandbox start latency.** Seconds per cold pod. Acceptable for tool calls;
   warm pools are an option only if measurements require them.

**Cost model.** Compute is 3 mid-size nodes at the customer's own rate (plus
GPU nodes if models run locally; then GPUs dominate). With external models the
dominant cost is tokens. Worked example with **hypothetical** prices; replace
them with the real price list:

```
calls/day    = DAU × turns/user × model calls/turn = 400 × 15 × 4 = 24,000
input/day    = calls × prompt tokens = 24,000 × 20,000           = 480 M
  cached 70 %   336 M × $0.10 / M ≈ $34
  uncached 30 % 144 M × $1.00 / M ≈ $144
output/day   = calls × 600 = 14.4 M × $4.00 / M                  ≈ $58
per month    ≈ 22 working days × $236                            ≈ $5,200
```

Cache hits make input cheaper, not free, and do not apply to output. Prompt
size (system prompt, memory, skills, tool schemas) is the biggest lever, so
the design spends effort on prompt caching, tool-schema size and per-user/team
budgets rather than on squeezing pods.

---

## 6. Gleam ↔ Python boundary

**Gleam (BEAM) owns everything that must be correct under concurrency and
must not crash together with an agent:** sessions and their ordering,
scheduling, access decisions, quotas, credentials references, registry, audit.

**Python (Hermes) owns the agent's reasoning loop:** prompts, tool-call
parsing, skill execution logic, memory editing semantics. It is stateless
between turns.

Contract (versioned, `runtime_api: v1`), pull-based:

1. **Lease.** Idle workers long-poll `POST /v1/turns:lease`. The hub hands out
   the next pending turn: `turn_id`, agent id and profile version, lease epoch,
   skill bundle digests, memory snapshot version, the new input (or the
   continuation point), tool profile id, and a **turn token** (JWT, 1–5 min,
   see sec. 7). The number of pending turns is the scaling signal for workers.
2. **Heartbeat.** While the turn runs, the worker extends the lease every
   ~30 s and receives a fresh turn token, so a long turn never outlives its
   token; the turn of a lost worker is re-leased from the last checkpoint.
3. **Work.** The worker pulls what it needs through the hub internal API with
   the turn token (only this agent's data) and calls the model gateway and the
   MCP hub with the same token.
4. **Events** stream back as newline-delimited JSON: `token`,
   `tool_call.started`, `tool_call.finished`, `checkpoint` (after every model
   or tool step), `memory.patch{base_version}`, `artifact`, `final`, `error`.
5. **Pause instead of waiting.** If the MCP hub answers a tool call with
   "approval required", the worker emits `checkpoint` and ends the turn as
   `pending_approval`. The hub asks the user; on approval it enqueues a
   continuation turn whose token carries the approval id, and the MCP hub runs
   the approved call. Nothing holds a worker or a token while a human decides.
6. **Cancel.** The hub can cancel a turn (user pressed stop, agent deleted,
   lease lost); the worker stops at the next step boundary.
7. The hub applies memory patches with compare-and-set on the version, checks
   the lease epoch on every write, writes audit events and forwards the stream
   to the channel.

Rules:

- Workers never connect to PostgreSQL and never hold credentials for tools.
- Contract changes are additive within a major version; the hub can talk to
  N and N-1 workers during a rollout.
- Python runs in separate processes/pods, never inside the BEAM VM (no
  in-VM Python bridges): a Python crash, memory blow-up or GIL stall must not
  take the hub down, and the two scale independently.
- The `kumoren-runtime` adapter is the place where Hermes upgrades are
  absorbed. Every Hermes bump runs the eval suites (sec. 9) before rollout.
  Pluggable storage is something to upstream to Hermes rather than patch.

**On hot code upgrades.** BEAM can swap code in a running node, but Kumoren
does not use it: on Kubernetes immutable images with rolling restarts are
simpler and safer, and session actors are cheap to recreate from PostgreSQL.
What we take from BEAM is the actor per agent, supervision trees and cheap
concurrency, not hot upgrades.

---

## 7. Access layer

Questions the layer answers: **who is the human**, **what may the agent do on
the human's behalf**, **what do teams share**, **who administers what**, and
**which engine decides**.

### 7.1 Who is the human (authentication)

| Option | Verdict |
|---|---|
| Direct OIDC to the customer IdP (Entra ID, Okta, Keycloak, ADFS via OIDC) | **v1 default.** No extra IAM product to run. |
| Bundled Keycloak as IdP broker | Optional subchart for pilots without an IdP, and for SAML-only IdPs. Not mandatory: a second large stateful system to operate. |
| Local username/password | Only for single-node trials; disabled by default in cluster mode. |
| SCIM provisioning | Enterprise edition. v1 maps IdP group claims to teams at login and uses short sessions so a disabled account loses access quickly. |

Identity key: `(issuer, subject)`. Login names and e-mails are attributes.

### 7.2 What the agent may do on the human's behalf (delegation)

| Option | Verdict |
|---|---|
| Agent holds the user's raw credentials (password, long-lived token) in its files/env | **Rejected.** The agent process can read them; text-matching guards are not a boundary. |
| Per-tool OAuth authorization-code flow; refresh tokens encrypted in the MCP hub vault; gateway injects the access token per call | **v1 default** for personal tools. |
| Team service credentials stored in the MCP hub vault, usable only by team agents | **v1 default** for team tools. |
| Token exchange (RFC 8693) with `act` claim at the IdP | **Later/EE**, where the IdP and the downstream APIs support it. Few downstream APIs understand it today. |
| Explicit offline grant for background jobs (user consents once, can revoke in UI) | **v1**, required for scheduled agent work without a live session. |

Every turn gets a **turn token** minted by the hub: subject = agent, actor =
user, team ids, granted tool scopes, model policy, expiry 1–5 minutes. The
model gateway and the MCP hub verify it locally (signature check, no call back
to the hub). Credentials for tools never leave the MCP hub.

Mutating tools can require approval: the MCP hub refuses the call with
"approval required", the turn pauses (sec. 6, step 5), the user gets
Approve/Deny in the channel and the approved call runs in a continuation turn.
The decision becomes part of the audit record.

### 7.3 Team environments and shared skills

- A team has admins and members (from IdP groups or managed in the hub).
- Team agents act with team credentials and team budget; members can use
  them; their memory is shared within the team by policy.
- Skills flow platform → team → personal. Team admins publish team skills;
  platform admins publish platform skills and can forbid a skill everywhere.
- Default for every signed-in user: a working personal agent with the default
  skill set and the default tool profile. No ticket to see an empty catalog.

### 7.4 Admin roles

| Role | Can | Cannot |
|---|---|---|
| Platform admin | IdP config, models, MCP servers, platform skills, quotas, versions | read users' memory or conversations by default |
| Security auditor | read audit log, export to SIEM, view policy decisions | change config |
| Team admin | team members, team skills, team tools and credentials, team budget | other teams |
| Member | own agent, own tool connections, use team agents | — |
| Break-glass | time-limited access to a user's data with reason | act silently: every use is audited and notified |

### 7.5 Policy engine: OPA vs Cedar vs own

The core rule is: *user X lets agent A call tool T of MCP server S on resources
of team Y, maybe with human approval.* It mixes relationships (membership,
ownership) with per-call context (delegation, scopes, approval).

| Criterion | Own RBAC in Postgres | Cedar | OPA (Rego) | OpenFGA / SpiceDB |
|---|---|---|---|---|
| License | ours | Apache-2.0 | Apache-2.0 | Apache-2.0 |
| Runs in the BEAM hub | native | as a port process (small Rust binary), not a NIF: a crashing NIF takes the VM down | via Wasm runtime or sidecar, awkward | separate service only |
| Runs in Python/Rust gateways | via claims in turn token | `cedarpy` / native Rust | Wasm or sidecar | network calls |
| Fit for delegation + context | good for v1 | excellent (principal/action/resource/context, default deny, forbid overrides) | good; input types only if JSON schemas are maintained | weak: transient delegation as tuples |
| Reviewable by security teams | weak (rows/code) | strong (readable, schema-validated) | strong for infra teams, steep for app rules | medium |
| Ops cost | none | low (library) | low–medium | a new stateful service |

**Decision:** v1 uses our own RBAC + delegation tables in PostgreSQL behind an
`Authorizer` interface, with decisions cached in the hub and resolved scopes
carried in the turn token. Enterprise edition adds **Cedar** as the policy
language (same `Authorizer` interface; a port process next to the hub, a
native library in the gateways) so customers can review and write policies.
OPA is rejected because it does not embed into BEAM (sidecar or Wasm) and its
application-level type checking depends on JSON schemas maintained next to
Rego, while Cedar has entities, actions and schema validation built in.
OpenFGA/SpiceDB are rejected because a separate graph
service is unjustified at ~30 teams and handles per-call delegation poorly.
What would change the choice: customers that already run OPA centrally and
demand it, or permission graphs with deep sharing hierarchies.

Every authorization decision emits an audit event (principal, actor, action,
resource, decision, rule id).

---

## 8. Observability

### 8.1 Logs

- All components write structured JSON logs to stdout (one schema, with
  `trace_id`, `span_id`, `agent_id` hash, `team_id`, `module`), so the
  customer's existing collector ships them to their SIEM/log store.
- **Audit is a separate stream**, not a log level: append-only `audit_events`
  table plus a dedicated stdout/webhook sink. Fields: `event_id` (UUIDv7),
  `timestamp`, `actor_type` (user/agent/service/system), `actor_id`,
  `on_behalf_of`, `team_id`, `session_id`, `trace_id`, `category`
  (`agent.turn`, `tool.invocation`, `skill.lifecycle`, `auth`, `policy`,
  `admin`), `action`, `target`, `decision`, `rule_id`, `approval_by`,
  `input_digest`/`output_digest` (SHA-256, not raw payloads), optional
  redacted summary.
- Raw prompts and tool payloads are not logged by default; content capture is
  a per-team policy with redaction.
- Enterprise: hash-chained audit, WORM export to object storage, SIEM
  connectors.

### 8.2 Metrics (OpenTelemetry)

| Metric | Type | Labels (bounded) |
|---|---|---|
| `kumoren_agent_turns_total` | counter | agent_kind, skill, status |
| `kumoren_agent_turn_duration_seconds` | histogram (with exemplars → trace) | agent_kind, status |
| `kumoren_llm_ttft_seconds` | histogram | model, provider |
| `kumoren_llm_tokens_total` | counter | model, provider, token_type (input/output/cache_read/cache_write) |
| `kumoren_llm_fallbacks_total` | counter | from_model, to_model, reason |
| `kumoren_tool_calls_total` | counter | mcp_server, tool, status, error_type |
| `kumoren_tool_call_duration_seconds` | histogram | mcp_server, tool |
| `kumoren_policy_denials_total` | counter | action_category, rule |
| `kumoren_approvals_total` | counter | outcome |
| `kumoren_sandbox_runs_total` / duration | counter / histogram | driver, status |
| `kumoren_queue_depth`, `kumoren_active_sessions` | gauge | pool |
| `kumoren_eval_score` | gauge | suite, target_version |

**Per user and per agent** (tokens, cost, turn latency, tool-call errors) are
measured, but not as metric labels: user ids would explode cardinality in any
Prometheus-style store. They are span attributes and rows in a `usage` table.
The hub is the only writer: it records turn latency itself and receives token
and tool-call events from the gateways (in the enterprise cluster setup the
same events also go to ClickHouse). Rows join to traces by `trace_id`. Quotas,
chargeback, per-agent dashboards and the "my usage" screen read from there.
Small single-node installs may switch on per-user metric labels explicitly.

### 8.3 Tracing agent steps

One trace per turn:

```
agent.turn (hub)
├── runtime.turn (worker)
│   ├── gen_ai.chat  ×N      model, tokens, actual model, cache hits
│   ├── mcp.tools/call ×M    server, tool, policy decision, approval
│   │   └── upstream call
│   ├── sandbox.run          driver, exit status, duration
│   └── memory.patch         base/new version
└── channel.deliver
```

The OpenTelemetry GenAI semantic conventions are still in development status
(not stable) in 2026, so attribute mapping lives in one small module per
language and follows `OTEL_SEMCONV_STABILITY_OPT_IN`. Export is plain OTLP.
The core does not bundle an LLM-observability product; customers can point
OTLP at whatever they run (Langfuse, Phoenix, a Grafana stack). The
enterprise cluster bundle offers an OTel collector with PII scrubbing and
ClickHouse.

---

## 9. Quality: evals

- **Offline datasets per skill and per agent profile**, versioned with the
  skill bundle: `evals/<suite>/cases.jsonl` in three buckets — golden path,
  edge cases (tool failures, empty results), adversarial (prompt injection,
  exfiltration attempts).
- **Judges:** deterministic checks first (right tool, argument schema, no
  secrets in output), then LLM-as-judge with a different model than the one
  under test, pairwise with order swapping for A/B comparisons.
- **Regression gate** runs when a shared skill is published, when a team or
  platform default model changes, and when the runtime (Hermes) version
  changes. Default policy: safety cases must stay at 100 %; deterministic
  checks must not drop more than 1 %; judge score must not drop by a
  statistically significant margin; p95 latency and cost per turn stay within
  limits. Failing gate blocks rollout of that skill/model/runtime version for
  the affected scope.
- **Online feedback:** 👍/👎 and corrections in the UI linked to `trace_id`;
  implicit signals (rephrase within a minute, cancel, tool failure,
  escalation). A sampled share of traffic is scored asynchronously.
- **Closing the loop:** negative traces go, after redaction, to a review queue
  from which a team admin promotes them into the skill's dataset.
- v1 scope: the dataset format, the runner and the gate for platform skills
  and runtime upgrades; online scoring and team-level dashboards later.

---

## 10. Stack

| Layer | Choice | Rejected alternatives |
|---|---|---|
| Hub language | **Gleam on BEAM** with Erlang libraries via FFI where Gleam has none ([ADR-0002](adr/0002-language-gleam-on-beam.md)) | Elixir (strong runner-up, same runtime), Go (no actor model, locks instead of mailboxes), Python (poor fit for thousands of long-lived sessions next to CPU-heavy agent work) |
| HTTP | Wisp + Mist | — |
| PostgreSQL access | `pog` + `squirrel` (typed SQL) | ORM |
| OIDC / JWT | Erlang `oidcc`, `jose` via FFI | writing OIDC/JWT in Gleam |
| Telemetry in hub | Erlang `opentelemetry` SDK via FFI | — (no Gleam-native SDK) |
| Queue and scheduler | PostgreSQL `SKIP LOCKED` queue in the hub | Temporal, Redis/NATS (another stateful system on-prem), Oban (Elixir, awkward from Gleam) |
| Agent runtime | Hermes (Python) via `kumoren-runtime` | hard fork |
| Model gateway | LiteLLM MIT core behind own quota layer | LiteLLM enterprise (license conflict with our EE), SaaS-first gateways (no air-gap), own full gateway (provider streaming formats are a maintenance trap) |
| MCP data plane | agentgateway (Rust) | own MCP proxy, desktop-oriented or cloud-tied gateways |
| Database | PostgreSQL 16+ (pgvector later), CloudNativePG when bundled | SQLite, DB per user, separate vector DB |
| Object store | customer S3; bundled S3 server only for pilots | depending on a single community object-store distribution |
| Kubernetes integration | Helm chart + reconcile loop inside the hub (namespace-scoped) | CRD operator in v1 (CRD and ClusterRole approvals block installs), operator in Gleam (no Kubernetes client) |
| Installer CLI | Go, single static binary | BEAM/Python for a CLI |
| Frontend | **TypeScript + React** ([ADR-0010](adr/0010-frontend-typescript.md)) | Lustre (Gleam), HTMX, SvelteKit |

### Where Gleam is the wrong tool (and what we use instead)

| Need | Why not Gleam | What instead |
|---|---|---|
| Kubernetes API | no Gleam Kubernetes client | thin HTTP calls for the handful of verbs the hub needs; any future operator in Go |
| OpenTelemetry, OIDC, JWT | no mature Gleam packages | Erlang libraries via FFI with typed wrappers and runtime decoders at the boundary |
| MCP and model gateways | high-throughput protocol proxies, fast-moving specs | agentgateway (Rust), LiteLLM (Python) |
| Sandbox, installer CLI | OS-level and single-binary work | container runtime features, Go |
| Rich admin/chat UI | small UI component ecosystem | TypeScript + React |
| Hiring | niche talent pool, thinner AI-assistant support | hire BEAM/Elixir engineers; Gleam is learnable in weeks |

Exit plan: Gleam compiles to ordinary BEAM modules. If Gleam stalls, new code is
written in Elixir in the same release and supervision tree; the architecture,
images and charts do not change.

---

## 11. Data, encryption, backup

- One PostgreSQL for all platform state: registry, sessions, memory, skills
  metadata, schedules, queue, usage, audit, encrypted credentials.
- Row-level security by owner; workers have no database access.
- Encryption: TLS in transit; disk/storage-class encryption at rest; secrets
  and tool credentials encrypted with a master key from a KMS or Kubernetes
  secret, loaded at start (no manual unseal). Per-user envelope encryption
  with crypto-shredding on offboarding is an enterprise feature.
- Residency: data stays in the customer's database and object store; in our
  cloud, a deployment per region.
- Backup: one database plus one bucket. Backups are verified by automatic
  restore into a scratch instance, not by the job exit code. Restore drills
  are a built-in admin operation. Restore always runs before the first new
  backup after an incident.
- Tiered isolation for regulated customers (EE): database per team, or a
  dedicated database for a group of users, chosen per tenant by the hub's
  directory; the runtime sees no difference.

---

## 12. Upgrades

- One platform version = one set of images and one chart. Runtime image
  versions are chosen by the hub, not by hand-edited values.
- Database migrations are a separate step with retries and follow
  expand → migrate → contract; readiness stays red until the schema is at the
  expected version.
- Runtime rollout: canary worker pool, cohort routing by team, rollback by
  switching routing; workers drain on SIGTERM after finishing the current
  step; checkpoints after each model/tool step.
- Eval gate (sec. 9) before a new runtime or default model reaches everyone.

---

## 13. Open core boundary

Rule: **everything one team needs is open; what is needed for scale, control
and procurement is paid.**

- Open (Apache-2.0): hub, runtime adapter, skills hub, MCP hub integration with
  vault and approvals, memory, model gateway integration with basic quotas,
  sandbox drivers, OIDC login, built-in RBAC, JSON audit stream, OTLP, eval
  runner and gates, single-node and cluster install.
- Enterprise (commercial): SCIM and offboarding automation, Cedar policies
  editable by customers, token exchange/OBO integrations, immutable audit and
  SIEM connectors, DLP/PII routing, per-user envelope encryption, chargeback,
  certified skill registry with approval, HA bundles and air-gap tooling,
  tiered data isolation, support/SLA.

Contributions under DCO. Hermes stays MIT upstream; its notice is kept.

---

## 14. MVP and later

| MVP (first 3 months) | Later |
|---|---|
| Hub with session actors, scheduler, registry, rollout | multi-region, DB per team |
| Hermes runtime pool via `kumoren-runtime` | second runtime behind the same contract |
| Web UI + one messenger | more messengers |
| OIDC login, Postgres RBAC, turn tokens, OAuth tool connections, offline grant | SCIM, Cedar, token exchange |
| MCP hub: agentgateway + vault + catalog + `search/describe/call` + approvals | semantic tool discovery, tool marketplace |
| Model gateway: LiteLLM core + quotas + actual-model reporting | DLP routing, chargeback |
| Memory in Postgres with full-text search | pgvector, envelope encryption |
| Hardened sandbox pods/containers, egress proxy | warm pools, gVisor/Kata by default |
| JSON logs, audit stream, OTLP traces and metrics, usage table | bundled ClickHouse/collector, dashboards |
| Eval format, runner, gate for platform skills and runtime upgrades | online scoring, team eval dashboards |
| Helm install with preflight; docker compose single-node | air-gap bundle, all-in-one image, managed cloud |

Not in the MVP on purpose: custom LLM or MCP proxies, Temporal/Kafka/Redis,
CRD operator, bundled IdP as a requirement, warm sandbox pools, envelope
encryption, multi-messenger parity.

---

## 15. Problems this design answers

Lessons from building an earlier in-house agent hub on the same agent runtime,
anonymized. Each line: what hurt → where Kumoren addresses it.

| # | What hurt | Kumoren answer |
|---|---|---|
| 1 | Quota counted in limits; a fixed per-app core plus always-on per-user agent pods exhausted CPU long before real usage | stateless runtime pool, no per-user pods, requests ≈ limits (sec. 5) |
| 2 | Every component needed its own Service; Service quota ran out first and a GitOps sync over quota rejected the whole batch | object count does not grow with apps or users (sec. 1.10, 4) |
| 3 | One ReadWriteOnce volume for all state pinned every pod to one node and was a single point of failure | state in Postgres + object store; pods have no persistent volume (sec. 11) |
| 4 | A headless browser in each agent pod caused OOM kills and forced every agent to the largest size | heavy tools in on-demand sandboxes (sec. 1.8) |
| 5 | Memory server trusted a client-supplied bank id; per-user isolation impossible | server-side ownership with RLS (sec. 1.6) |
| 6 | Deleting a user left memory and runtime flags behind; a new user with the same login could inherit state | lifecycle keyed by `(iss, sub)`, one verified operation (sec. 1.1) |
| 7 | Agents wrote state outside the persistent directory; sessions lost while pod was Ready | runtime writes only through the storage API; readiness includes a test write (sec. 1.2, 4) |
| 8 | Migration ran once at start and swallowed errors; Ready pod answered 500 | migrations as a retried step; readiness checks schema version (sec. 12) |
| 9 | Encryption key unsealed by hand after every restart; backup could overwrite good backups before restore | master key loaded at start; restore before backup (sec. 11) |
| 10 | No write access to the shared secret store made the credential design unworkable | platform stores its own encrypted secrets; external store optional (sec. 11) |
| 11 | Secret path without a value passed CI but blocked rollout | preflight checks every value (sec. 4) |
| 12 | Apps could reference other apps' secrets; egress open to the internal range | tenant boundary in hub policy; default-deny egress via proxy (sec. 1.8, 7) |
| 13 | On misconfiguration agents fell back to running inside the app process next to superuser credentials | agents never run in the hub; failures fail closed (sec. 6) |
| 14 | Agent and tool processes shared a uid; credential files readable by the agent | credentials only in the MCP hub vault (sec. 7.2) |
| 15 | Place of personal credentials redesigned four times, each forcing migration and reconnects | one place from day one: MCP hub vault (ADR-0006) |
| 16 | Images replaced the system trust store, breaking IdP key fetching behind a corporate CA | CA bundle added, never replaced (sec. 4) |
| 17 | Background jobs had no user token | explicit offline grant (sec. 7.2) |
| 18 | External MCP clients could not self-register; manual tokens | MCP hub as OAuth 2.1 server with dynamic registration (sec. 1.4) |
| 19 | Tool access needed manual IdP groups; new teams saw an empty catalog | default tool profile for everyone; policies for the rest (sec. 7.3) |
| 20 | App and agent image tags drifted | one version, runtime image chosen by the hub (sec. 12) |
| 21 | A release spanned three repos and a GitOps chain; merge order broke reconciliation | rollout is a hub function; GitOps optional (sec. 1.1, 12) |
| 22 | Each update of a shared service needed a cluster-admin change | cluster admin involved once (sec. 4) |
| 23 | Runtime ownership model reversed within days | boundary fixed in ADR-0001 before code |
| 24 | Nightly backup failed silently for days; job status proved nothing | backup verified by restore (sec. 11) |
| 25 | Losing the shared volume meant new keys and every user re-linking credentials; restore never rehearsed | all state in one DB, keys wrapped by KMS, restore drills (sec. 11) |
| 26 | Empty catalog after first login | working default agent on first sign-in (sec. 7.3) |
| 27 | Onboarding a team took a long manual guide, IdP and DNS changes, cluster permissions | a team is a record in the hub (sec. 1.10) |
| 28 | Hundreds of tools, mostly unused, many destructive; full schemas in search ate most tool context | curated profiles, `search/describe/call`, destructive hidden (sec. 1.4) |
| 29 | Ready status, redirects and empty crash logs hid failed rollouts; tracing bolted on late | readiness by dependencies, digest visible, OTel from day one (sec. 4, 8) |
| 30 | Model listings showed uncallable models; silent fallback; per-user keys and quotas added late | probed availability, explicit fallback, quotas and BYOK (sec. 1.7) |
| 31 | Egress allow-lists by CIDR missed real endpoints; failures only at runtime | egress by name with preflight resolution (sec. 4) |

---

## 16. Open questions

1. **Spike (two weeks)** on the risky parts, not on mature libraries: Hermes as
   a library behind the `kumoren-runtime` storage adapter; the pull-based turn
   lifecycle (lease, heartbeat, checkpoint, pause/continue); actor ownership
   across hub replicas (lease epoch, inbox, `LISTEN/NOTIFY` through `pog`);
   the LiteLLM custom-auth hook in the MIT core. OIDC and OpenTelemetry via
   Erlang libraries get a smoke test only. If the Gleam side fails, the hub
   moves to Elixir on the same architecture.
2. **First messenger and first design partner**, which decide the channel
   adapter and the first MCP integrations.
3. **Measured numbers** for concurrency, worker memory and token volume from
   the first pilot (prompt size above all), to replace the estimates in
   section 5.
4. **Per-user metrics.** "Metrics per user and agent" are delivered as the
   `usage` table and span attributes, not as metric labels (sec. 8.2); to
   confirm with the product owner.

## Sources and confidence

The design was worked out in several Google AI Mode threads (core, data,
deployment, isolation and access, observability, language) with a
devil's-advocate pass on each, then checked against package registries and
repositories in December 2026: Gleam packages on hex.pm (`lustre` 5.8.0,
`wisp` 2.2.2, `mist` 6.0.3, `pog` 4.1.0, `squirrel` 4.7.0, `gleam_otp` 1.3.0),
Erlang `oidcc` 3.9.2, `jose` 1.11.13, `opentelemetry` 1.7.0; agentgateway,
Cedar and kubernetes-sigs/agent-sandbox are Apache-2.0. Claims about project
roadmaps, renames and market adoption that could not be verified are not used
as reasons for decisions.
