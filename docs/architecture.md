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
   existing Kubernetes cluster and serves ~1,000 users. Every user has an agent
   with a place of its own, but agents sleep when idle: pods follow the agents
   that are awake, not the headcount. Heavy work runs on a separate compute
   plane with a queue and quotas.
2. **Run on one machine.** The same code and images run on a single host
   (`docker compose`) for trials, small teams and development.
3. **Be enterprise-grade by construction.** SSO, delegated access for agents,
   audit, metrics, traces and evals are part of the core, not add-ons.

Every major element is a module behind an explicit interface, so it can be
replaced by another implementation or switched off.

---

## 1. System elements

```
 CONTROL PLANE                                                       COMPUTE PLANE
 channels ─► hub (Gleam/BEAM) ─► agent pod per awake agent ──job──► runners (Gleam)
 web, chat   sessions, access,   agent: Hermes (Python)              executors:
 messengers  skills, schedules,  terminal: light commands            kubernetes | local
             job queue, quotas      │          │                     (slurm, ssh later)
                                    ▼          ▼                     CPU / GPU pools
                                  model      MCP hub
                                  gateway    (tools)
   state: PostgreSQL + object store (workspace snapshots, job logs, artifacts)
   telemetry: OpenTelemetry
```

The **control plane** decides: who the user is, which agent handles a message,
which skills, tools, models and credentials it may use, what it remembers, what
runs next. The **compute plane** executes heavy work it is given: builds, test
suites, data processing, model training, long scripts. It knows nothing about
conversations, skills or memory ([ADR-0013](adr/0013-control-and-compute-planes.md)).

### 1.1 Hub (control plane)

The hub is the only stateful brain of the platform. It is a BEAM application
written in Gleam (see [ADR-0002](adr/0002-language-gleam-on-beam.md)).

- **Session actors.** One lightweight BEAM process per *active* user or team
  agent. It owns that agent's mailbox: messages from the web UI, messengers and
  scheduled jobs are queued and executed one turn at a time. This removes the
  classic lost-update race where a scheduled job and a live message both read
  and rewrite the agent's memory. The actor hibernates after inactivity; its
  state lives in PostgreSQL, so a restart only costs a reload.
- **One active hub replica plus a standby** in the MVP. Leadership is a
  PostgreSQL advisory lock; the leader's epoch is carried in turn tokens and
  checked on writes, so a paused former leader cannot commit. Failover takes
  seconds and turns in flight are retried. One BEAM node holds hundreds of
  thousands of processes, so 1,000 agents fit on one node many times over.
  Per-agent leases across several active replicas (lease table, inbox table,
  `LISTEN/NOTIFY` wake-ups) are deferred until one node is CPU-bound or a
  zero-downtime hub is required ([ADR-0001](adr/0001-control-plane-and-runtime-boundary.md)).
- **Agent pods.** The hub starts an agent's pod when a turn arrives, stops it
  after idle time and restores its workspace from the latest snapshot
  (section 1.2).
- **Job queue.** Jobs for the compute plane, their quotas and their events
  (section 1.8).
- **Scheduler.** Scheduled agent jobs and background work run from a
  PostgreSQL queue (`SELECT … FOR UPDATE SKIP LOCKED`). Nothing keeps a pod
  awake at night to run a cron.
- **Registry and lifecycle.** Users, teams, agent profiles, versions,
  enrollment, export and deletion of a user are single hub operations keyed by
  the stable identity `(issuer, subject)`, never by login name.
- **Rollout of runtime versions.** The hub knows which runtime image and
  protocol version every turn used, starts pods of a canary cohort with the new
  image and rolls back without a GitOps round-trip.
- **Admin API and UI backend.** Everything an admin does in the UI is an API
  call to the hub; the API is the product surface for automation.

### 1.2 Agent runtime: a sleeping pod per agent

Every personal or team agent gets an **agent pod** that runs Hermes unchanged
against its own **workspace**: the Hermes home directory (sessions, memory
files, skills cache, its own config) plus working files, installed user-space
packages (`uv`, `npm`, `cargo` caches) and repositories.
[ADR-0001](adr/0001-control-plane-and-runtime-boundary.md) records the choice,
[ADR-0014](adr/0014-agent-runtime-hermes-python.md) why the runtime stays
Python Hermes for now.

- Two containers: `agent` (Hermes plus the thin `kumoren-runtime` package;
  holds the short-lived turn token) and `terminal` (a shell for light commands:
  file edits, `git`, search, short scripts; no token; small CPU/RAM limit and a
  per-command timeout). Both mount the workspace; egress goes through the
  egress proxy.
- **Scale to zero.** After 10–15 minutes with no turn, no interactive session
  and no running foreground process, the hub stops the pod. The workspace is
  saved to the object store as a content-addressed, deduplicated snapshot at
  every turn end (when Hermes is idle, so the snapshot is consistent) and on
  sleep. A message, a scheduled job or a finished compute job wakes the pod; the
  hub restores the latest snapshot. Target: ≤10 s at p95 for workspaces under
  2 GB; the web UI wakes the pod when the user opens a chat.
- What does not survive sleep: running processes, open sockets, anything
  outside the workspace (system packages belong in the image). A background
  process keeps the pod awake for at most 2 hours without a turn; longer work
  is a job (section 1.8).
- `kumoren-runtime` is the only Python we write: a channel adapter that takes
  turns from the hub, configuration that points models at the model gateway
  and tools at the MCP hub, a terminal backend that runs commands in the
  `terminal` container, and the `compute` tools for jobs.
- Alternative behind the same runtime contract: a **stateless worker pool**
  that imports Hermes as a library with its file model redirected to a storage
  API. Four times cheaper in agent compute, but no working directory or
  background processes, and the storage adapter is a rewrite of a large part
  of Hermes (section 5 compares the variants).

The Gleam ↔ Python boundary is described in section 6.

### 1.3 Skills hub

A versioned registry of `SKILL.md` bundles with three levels:
**platform → team → personal**. A lower level can add skills and override by
name; a platform admin can pin or forbid skills.

- Storage: metadata and versions in PostgreSQL, bundle files in the object
  store, addressed by SHA-256 digest; agent pods fetch bundles by digest into
  the Hermes skills directory when they wake.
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

The agent's long-term memory is what Hermes keeps in its workspace
(`MEMORY.md`/`USER.md` style records, session database, skills it wrote). It
travels with the workspace snapshot, so Hermes memory semantics are kept
unchanged. The hub keeps what the platform itself needs in PostgreSQL with
row-level security by owner: the conversation record shown in the UI, a search
index over it, and the snapshot chain per agent. The server decides which
workspace a pod gets; a client never chooses it by id.

Interface `MemoryStore` (read snapshot, apply patch with base version, search,
export, delete) remains the contract for the stateless-pool alternative and for
an external memory service. Export and deletion of a user cover rows and
snapshots in one operation.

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

### 1.8 Compute plane (jobs and interactive sessions)

The agent pod only directs and runs light commands. Builds, test suites, data
processing, model training and long scripts are **jobs** on a separate CPU/GPU
pool with a queue, quotas and artifacts in the object store
([ADR-0013](adr/0013-control-and-compute-planes.md)).

**Job spec** (`kumoren.dev/job/v1`), submitted by the agent through the
`compute` MCP server of the hub (`job.submit`, `job.status`, `job.logs`,
`job.cancel`, `session.open`):

```yaml
image: registry.example/team/build@sha256:…   # digest, allowed registries only
command: ["make", "test"]
env: {CI: "1"}                                   # no secrets here
inputs:
  workspace: snap:sha256:…        # immutable snapshot of (part of) the workspace
  git: {repo: ..., commit: 3f2c…}
  artifacts: [sha256:…]
outputs: [build/report.xml, dist/]
resources: {cpu: 4, memory: 16Gi, gpu: {count: 1, class: a100}, disk: 50Gi}
limits: {deadline: 3h, retries: 1, budget_usd: 20}
grants: [s3:team-data/read, model-gateway, mcp:jira.read]   # names, not values
egress: [pypi.org, files.pythonhosted.org]
queue: default
priority: normal
idempotency_key: 2f1e…
```

- **Credentials for the job's lifetime.** At admission the hub checks each
  grant against the user's or team's policy and mints scoped tokens that expire
  at the deadline: object-store credentials for one prefix, a model gateway
  token with its own budget, an MCP token for named tools. The runner mounts
  them as files; they are revoked when the job ends and never appear in the
  spec, logs or artifacts. The job acts as `job:<id>` on behalf of the agent's
  principal and is audited as such.
- **Results and logs** go to `jobs/<job_id>/` in the object store: `logs/`
  (stdout and stderr in chunks, streamed live), `artifacts/` (by digest) and
  `result.json` (exit status, resource usage, artifact digests, reported
  metrics). The job row and its events are in PostgreSQL. The agent gets the
  summary and a bounded log tail, never the whole log in its prompt.
- **Waiting without holding a turn.** `job.submit` returns a job id and the
  turn ends with a checkpoint, as with approvals (section 6). When the job
  finishes, fails or hits its deadline, the hub puts `job.finished` into the
  agent's mailbox, wakes the pod and runs a continuation turn with the result.
  Only jobs expected to take under about a minute are awaited inside the turn
  (`wait: inline`). The user sees running jobs and live logs in the UI.
- **Interactive terminal versus batch.** Micro-commands run in the pod's
  `terminal` container with millisecond latency and are never queued.
  Heavy interactive work (debugging a training run, a GPU notebook, a shell on
  a big machine) is an **interactive session**: a leased container on the
  compute plane with an idle timeout and a maximum lifetime, reached through
  the hub's proxy (the JupyterHub / Dask Gateway model). Everything else is a
  batch job. Routing rule: GPU, more than the pod's limit, or longer than a few
  minutes → compute plane.
- **Runners pull work** like GitLab Runner: a runner registers with a token
  and its capabilities (executor, architecture, GPU classes, tags) and leases
  jobs from the hub queue, so it can live in another cluster, network zone or on
  GPU servers outside Kubernetes. Executors: `kubernetes` (one Job pod per job
  in the compute namespace; Kueue for GPU fair sharing if the cluster already
  has it), `local` (rootless Podman/Docker on the same host, cgroup limits,
  GPUs through CDI), later `slurm` (via `slurmrestd`) and `ssh`. The spec, API,
  artifact layout and agent tools are the same for every executor, so
  single-machine mode is the same contract with the `local` executor.
- **Queue and quotas** are hub tables: per-team concurrent CPU and memory,
  GPU-hours per period, priority classes; usage recorded per job for
  chargeback, in the spirit of Slurm accounting.
- **One-way exchange per phase.** A job reads immutable inputs and writes
  artifacts; it never syncs back into a live workspace. The agent applies
  results deliberately (unpack, apply a patch, read a report).
- Isolation is the same everywhere code runs (`terminal` container, jobs,
  sessions): non-root, read-only root file system except the workspace, all
  capabilities dropped, seccomp `RuntimeDefault`, default-deny egress through
  the egress proxy with a domain allow-list; `runtimeClassName` for gVisor/Kata
  where the cluster offers it ([ADR-0008](adr/0008-code-sandbox.md)).

What is taken from the reference systems and what is not: GitLab Runner — pull
model, tags, pluggable executors; Argo Workflows / Kubeflow Pipelines /
Airflow — container steps with artifacts in an object store, but not a DAG
engine at the core (the agent decides the next step after each result; Argo
and Kubeflow also need CRDs); Slurm — partitions, fair share, accounting, as a
future executor; Ray — inside a job for distributed work, not as the scheduler;
JupyterHub + Dask Gateway — per-user interactive servers behind a proxy with
idle culling.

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
| Agent runtime | turn intake + event stream + checkpoints (sec. 6) | Hermes in an agent pod per agent, via `kumoren-runtime` | stateless worker pool; a Gleam agent loop (ADR-0014) | — (required) |
| Skills hub | `resolve(agent) → [bundle digest]`, bundle fetch by digest | Postgres + object store | Git/OCI source | agents use only built-in skills |
| MCP hub | MCP Streamable HTTP; `search/describe/call`; credential API | agentgateway + our catalog/vault | any MCP gateway honoring turn tokens | only built-in tools |
| Workspace and memory | workspace snapshots (save, restore, export, delete); `MemoryStore` for the pool alternative | object-store snapshot chain + Postgres index with RLS | PVC per agent, external memory service | session-only agents |
| Model gateway | OpenAI-compatible HTTP + usage events to the hub | LiteLLM (MIT core) + Kumoren auth/quota hook | Envoy-based AI gateway, own thin proxy | runtime calls one configured endpoint directly, no quotas |
| Compute plane | job spec `kumoren.dev/job/v1`; runner protocol (register, lease, events, artifacts) | Gleam runner with `kubernetes` / `local` executors | `slurm`, `ssh` executors; external batch systems via MCP | heavy work refused; light commands only in the `terminal` container |
| Observability | OTLP export, JSON logs on stdout, audit events | OTel SDKs + optional bundled collector | any OTLP backend | no export; usage and audit tables remain |
| Evals | eval dataset format, `run(suite, target) → report` | eval suites run as compute jobs with the runtime image | external eval tool via OTLP/SDK | publish gates disabled |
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
| Install | `kumoren install` (a mode of the hub image) → preflight + umbrella Helm chart | `kumoren up` → `docker compose` (or all-in-one image for a trial) |
| Hub | 1 active + 1 standby (advisory lock) | 1 instance |
| Runtime | agent pods created and stopped by the hub (pods for awake agents only) | agent containers on the host, same scale-to-zero |
| Compute plane | runners with the `kubernetes` executor in a compute namespace (or other clusters, GPU hosts) | one runner with the `local` executor: rootless Podman, cgroup limits, GPUs through CDI; the hub never gets the Docker socket |
| Isolation of code execution | hardened `terminal` containers and job pods, NetworkPolicy default-deny + egress proxy, optional gVisor/Kata | rootless containers on an internal network + egress proxy, optional `runsc` |
| Isolation of data | Postgres RLS by owner; optional DB per team (EE) | Postgres RLS by owner |
| Database | external HA PostgreSQL (recommended) or bundled CloudNativePG | bundled PostgreSQL in a container/volume |
| Object store | customer S3-compatible storage (recommended) or bundled S3 server; workspace snapshots, job logs, artifacts | filesystem driver on a local volume |
| Secrets | Kubernetes Secrets or external secret store, master key from KMS/secret | file/env master key |
| Telemetry | OTLP to the customer's backend; optional bundled collector + ClickHouse (EE) | JSON logs on stdout, usage/audit tables, optional OTLP |
| HA / upgrades | standby hub, canary cohort of agent pods, runners drain | stop → migrate → start |
| Practical scale | ~1,000 users per install (tested target), more by scaling Postgres | ~50–100 users, limited by one host's CPU/RAM/IOPS |

Why not SQLite or "one static binary" for single-node:

- SQLite would mean two SQL dialects, two migration paths and write-lock
  contention once tens of users stream turns at the same time. The
  single-node mode is supposed to be the same product, so it uses PostgreSQL.
- The platform is a BEAM release (hub and runner) plus a Python runtime plus off-the-shelf
  gateways; there is no honest way to make that one static binary. The
  equivalent user experience is one command (`kumoren up`) and, for a quick
  trial, one all-in-one container image that supervises the processes and an
  embedded PostgreSQL.

Divergence traps we design against: anything that would live in process memory
in single-node mode (rate limits, quotas, schedules, locks) lives in PostgreSQL
in both modes, so single-node does not hide cluster bugs.

---

## 4. Install into somebody else's cluster

One command: `kumoren install --values my-values.yaml`. `kumoren` is a mode of
the hub image (`docker run … kumoren preflight|install`), not a separate
binary ([ADR-0011](adr/0011-install-helm-without-operator.md)).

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
the compute plane): hub, a runner, model gateway, MCP hub, egress proxy, web
UI; agent pods appear on demand; optionally PostgreSQL (CloudNativePG), an S3
server, an OTel collector.

What it asks from the cluster admin **once**: namespace(s), a service account
with a namespace-scoped Role (pods, jobs, secrets, configmaps, services), a
resource quota sized by the preset, the same for the compute namespace. No CRDs and no ClusterRole in the core. After that, adding
users, teams, agents and tools never needs a cluster change.

Minimal clusters (without GPU nodes for local models):

| Size | Nodes | vCPU | RAM | Storage |
|---|---|---|---|---|
| Pilot (≤100 users) | 1–3 | 12–16 | 48–64 GB | 100 GB SSD |
| Production (~1,000 users) | 6–8 at peak, 3–4 at night (autoscaled), plus compute pool | 60–100 + compute | 150–230 GB + compute | external HA Postgres + S3 |

Air-gapped: `kumoren bundle` packs the chart and all images; every subchart
honours a global image registry and pull secret; no runtime calls to the
internet (tokenizer caches bundled, telemetry off by default); the corporate CA
is **added** to the system trust store of every component, never replacing it.

---

## 5. Scale: 1,000 users

The numbers below are an estimate from typical agent profiles and must be
replaced by measurements in the first pilot. Prices are **hypothetical** and
only show proportions; replace them with the real price list.

**Load model.** 1,000 registered users; 35–45 % daily active (350–450);
10–30 turns per active user per day; a turn makes 3–8 model calls and spends
85–90 % of its time waiting for the model. Peak: 20–40 turns in flight.

**Awake agents.** An agent is awake from its first turn until 10–15 minutes
after its last one. In the busiest hour 25–40 % of daily active users are
awake (100–160 pods); background processes and interactive sessions keep
another ~10 awake: **100–170 agent pods at peak**, a few dozen at night.

**Long tasks and background work** (not in the earlier model):

| Kind | Assumption for 1,000 users | Where it runs | Load |
|---|---|---|---|
| Batch jobs (builds, tests, data, training) | 15 % of DAU (~60 users) submit 2–3 jobs a day; median 15 min, p95 3 h; 2–4 vCPU, 8–16 GB | compute plane; the agent pod sleeps meanwhile | 10–20 concurrent jobs at peak → 40–60 vCPU, 160–240 GB; 5–10 multi-hour jobs overnight |
| GPU jobs and sessions | per customer; capped by team GPU-hour quotas | compute plane, GPU pool | sized by the GPU budget, not by users |
| Background processes in the agent pod (dev server, watcher) | 5 % of DAU (~20 users) | `terminal` container; keeps the pod awake ≤2 h without a turn | +20 pods, included above |
| Scheduled agent turns (agent cron) | 30 % of users, 2 runs a day, ~3 min each | agent pod woken by the hub scheduler, with jitter | ~600 wake-ups, ~30 pod-hours a day, mostly off-peak |
| Waiting for a job or an approval | any | nothing: the turn ends with a checkpoint | 0 |

**Variants for the agent runtime**, compute for agents only (control plane,
PostgreSQL and gateways are the same for all variants, ~3 nodes). Pod request:
`agent` 0.25 vCPU / 0.6 GB + `terminal` 0.25 vCPU / 0.5 GB. Hypothetical
prices: node 8 vCPU / 32 GB = $200 a month, block storage $0.10 per GB-month,
object storage $0.02 per GB-month.

| Variant | Agent compute at peak | Workspace storage | Agents, $ per month | Keeps working directory and processes |
|---|---|---|---|---|
| Always-on pod per user | 1,000 pods: 500 vCPU, 1.1 TB → ~35 nodes | PVC 20 GB × 1,000 = 20 TB → $2,000 | ~$9,000 | yes, processes too |
| **Sleeping pod + object-store snapshots (chosen)** | 100–170 pods: 50–85 vCPU, 110–190 GB → 4–6 nodes at peak, 1–2 at night | ~1 TB after dedup → ~$20 + requests | **~$800–1,300** | directory yes; processes until sleep |
| Sleeping pod + PVC per user | as above | 20 TB block → $2,000 | ~$2,800–3,300 | directory yes; processes until sleep |
| Stateless worker pool + sandbox per turn | 10–12 workers + sandboxes: ~20 vCPU, 24 GB → 1 node | object store only | ~$200 | no |

Conclusions: the chosen variant needs about 6× less agent compute than
always-on pods (7–9× less money with their volumes) and about 4× more than the
stateless pool, but against tokens
(below, ~$5,200 a month) the difference between the last three rows is small.
The pool remains the alternative for chat-only agents at very large scale.
Namespace quota is not a constraint in this comparison: it is sized by the
install preset.

| Component | Sizing for 1,000 users |
|---|---|
| Agent pods | 100–170 at peak × 0.5 vCPU / 1.1 GB → 50–85 vCPU, 110–190 GB (autoscaled nodes) |
| Hub | 1 active + 1 standby × 1 vCPU, 1–2 GB |
| PostgreSQL + pooler | ~16 GB RAM; 50–70 GB of data per year (history, index, audit, jobs) |
| Object store | workspace snapshots ~1 TB (deduplicated) + 100–200 GB per year of uploads, artifacts, skill bundles + job logs with retention |
| Gateways (model, MCP, egress) | ~4–8 GB in total |
| Compute plane (CPU) | 40–60 vCPU, 160–240 GB at peak, autoscaled to near zero; GPU pool per customer |

**Bottlenecks, in order:**

1. **Model throughput and time-to-first-token.** 20–40 concurrent turns ×
   3–8 calls each with long prompts. Mitigation: prefix/prompt caching for the
   shared system prompt and tool descriptions, small curated tool profiles,
   quotas.
2. **Morning burst of wake-ups.** Hundreds of pods start around 09:00: image
   pulls and snapshot restores. Mitigation: images pre-pulled on nodes,
   snapshots restored lazily (Hermes home first, large directories on access),
   wake-up when the chat opens, a cap on concurrent wake-ups per node.
3. **Database connections.** Agent pods and runners never talk to PostgreSQL;
   they go through the hub API; the hub uses a pool; a transaction-mode pooler
   sits in front of PostgreSQL.
4. **Compute queue.** Heavy jobs wait under quota instead of starving agents;
   queue time is a metric and a reason to grow the pool.

**Cost model.** Compute is above. With external models the dominant cost is
tokens. Worked example with hypothetical prices:

```
calls/day    = DAU × turns/user × model calls/turn = 400 × 15 × 4 = 24,000
input/day    = calls × prompt tokens = 24,000 × 20,000           = 480 M
  cached 70 %   336 M × $0.10 / M ≈ $34
  uncached 30 % 144 M × $1.00 / M ≈ $144
output/day   = calls × 600 = 14.4 M × $4.00 / M                  ≈ $58
per month    ≈ 22 working days × $236                            ≈ $5,200
```

Cache hits make input cheaper, not free, and do not apply to output. Prompt
size (system prompt, memory, skills, tool schemas) is the biggest lever. Jobs
that call models use a token with their own budget from the job's grants.

---

## 6. Gleam ↔ Python boundary

**Gleam (BEAM) owns everything that must be correct under concurrency and
must not crash together with an agent:** sessions and their ordering,
scheduling, access decisions, quotas, credential references, registry, the job
queue and runners, audit.

**Python (Hermes) owns the agent's reasoning loop:** prompts, tool-call
parsing, skill execution logic, memory editing semantics, inside the agent's
own pod and workspace.

Contract (versioned, `runtime_api: v1`):

1. **Turn intake.** The hub wakes the agent pod if needed. The channel adapter
   of `kumoren-runtime` in the pod long-polls `POST /v1/turns:next` for *its*
   agent and gets: `turn_id`, profile version, hub epoch, skill bundle
   digests, the new input (or the continuation point and its payload: an
   approval or a job result), tool profile id and a **turn token** (JWT,
   1–5 min, see sec. 7).
2. **Heartbeat.** While the turn runs, the pod refreshes the turn token every
   ~30 s, so a long turn never outlives its token.
3. **Work.** Hermes calls the model gateway and the MCP hub with the token;
   light commands go to the `terminal` container; jobs go to the `compute`
   MCP server.
4. **Events** stream back as newline-delimited JSON: `token`,
   `tool_call.started`, `tool_call.finished`, `checkpoint` (after every model
   or tool step), `job.submitted`, `artifact`, `final`, `error`.
5. **Pause instead of waiting.** If a tool needs approval, or the agent
   submitted a job it is not awaiting inline, the turn ends with a
   `checkpoint` as `pending_approval` or `pending_job`. The hub resumes the
   agent with a continuation turn when the approval or `job.finished` arrives.
   Nothing holds a pod, a turn or a token while a human decides or a job runs.
6. **Turn end.** The pod snapshots the workspace (incremental, by content
   hash) and reports the snapshot digest; the hub records it as the agent's
   latest state.
7. **Cancel.** The hub can cancel a turn (user pressed stop, agent deleted,
   epoch changed); the pod stops at the next step boundary.

Rules:

- Agent pods and runners never connect to PostgreSQL and never hold
  credentials for tools.
- Contract changes are additive within a major version; the hub can talk to
  N and N-1 runtimes during a rollout.
- Python runs in separate pods/containers, never inside the BEAM VM (no in-VM
  Python bridges): a Python crash, memory blow-up or GIL stall must not take
  the hub down.
- `kumoren-runtime` is where Hermes upgrades are absorbed. Every Hermes bump
  runs the eval suites (sec. 9) before rollout. Changes Hermes needs go
  upstream first (section 17).

**On hot code upgrades.** BEAM can swap code in a running node, but Kumoren
does not use it: on Kubernetes immutable images with a standby are simpler and
safer, and session actors are cheap to recreate from PostgreSQL.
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
| `kumoren_agent_wakeups_total` / `kumoren_agent_wakeup_seconds` | counter / histogram | reason (message, schedule, job) |
| `kumoren_jobs_total` / duration / queue wait | counter / histogram | executor, queue, resource class, status |
| `kumoren_compute_quota_used` | gauge | resource (cpu, memory, gpu-hours), queue |
| `kumoren_queue_depth`, `kumoren_awake_agents` | gauge | queue / kind |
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
├── agent.wakeup             pod start, snapshot restore
├── runtime.turn (agent pod)
│   ├── gen_ai.chat  ×N      model, tokens, actual model, cache hits
│   ├── mcp.tools/call ×M    server, tool, policy decision, approval
│   │   └── upstream call
│   ├── terminal.exec        command class, exit status, duration
│   ├── job.submit           job id (the job is its own trace, linked)
│   └── workspace.snapshot   digest, bytes uploaded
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
| Queue and scheduler | PostgreSQL `SKIP LOCKED` queue in the hub, also for compute jobs | Temporal, Redis/NATS (another stateful system on-prem), Oban (Elixir, awkward from Gleam) |
| Compute runner | mode of the hub release (Gleam), `kubernetes` and `local` executors ([ADR-0013](adr/0013-control-and-compute-planes.md)) | Argo/Kubeflow as core (CRDs, DAG engine where the agent is the orchestrator), Ray as scheduler, Slurm as a requirement |
| Agent runtime | Hermes (Python) in an agent pod via `kumoren-runtime` ([ADR-0014](adr/0014-agent-runtime-hermes-python.md)) | Gleam rewrite now, hard fork, Hermes as a library in a stateless pool |
| Model gateway | LiteLLM MIT core behind own quota layer | LiteLLM enterprise (license conflict with our EE), SaaS-first gateways (no air-gap), own full gateway (provider streaming formats are a maintenance trap) |
| MCP data plane | agentgateway (Rust, Linux Foundation, third-party binary) ([ADR-0006](adr/0006-mcp-hub.md)) | own MCP proxy in Gleam, desktop-oriented or cloud-tied gateways |
| Database | PostgreSQL 16+ (pgvector later), CloudNativePG when bundled | SQLite, DB per user, separate vector DB |
| Object store | customer S3; bundled S3 server only for pilots | depending on a single community object-store distribution |
| Kubernetes integration | Helm chart + reconcile loop inside the hub (namespace-scoped) | CRD operator in v1 (CRD and ClusterRole approvals block installs), operator in Gleam (no Kubernetes client) |
| Installer / preflight | mode of the hub image ([ADR-0011](adr/0011-install-helm-without-operator.md)) | Go single binary (a third language of our own for ~1 k lines) |
| Frontend | **Lustre (Gleam)**, JavaScript web components for editor/diff/charts ([ADR-0010](adr/0010-frontend-lustre.md)) | TypeScript + React (exit option), HTMX, SvelteKit |

### Everything in Gleam? Component by component

The question was whether a mix of Gleam, Python, Rust, Go and TypeScript is
justified when Gleam covers the server and the web. Line counts are estimates
for our own code; "cost" is what we pay compared with the alternative.

| Component | Choice | Our code | Gleam instead of ready-made: what we would lose | Cost / risk of the choice |
|---|---|---|---|---|
| Hub (control plane) | **Gleam** | 15–25 k lines | — | the core; nobody else provides it |
| Compute runner | **Gleam** (mode of the hub release) | 3–5 k | — | Kubernetes and Podman APIs called over HTTP by hand (no Gleam client) |
| Web UI | **Gleam (Lustre)** | 10–15 k | React ecosystem: editor, diff, charts come in as web components | dense admin screens; React stays the exit |
| Installer / preflight | **Gleam** (hub image mode) | ~1 k | a single static Go binary | needs Docker or Helm on the admin machine, which an installer of a Helm chart needs anyway |
| Model gateway | **ready: LiteLLM (MIT core)** + ~0.5–1 k auth/quota hook | 0.5–1 k | in Gleam: 8–15 k lines plus every provider's streaming format change | a Python process we operate but do not write |
| MCP data plane | **ready: agentgateway** + catalog/vault/approvals in the hub (4–6 k Gleam) | 4–6 k | in Gleam: +3–5 k lines and MCP spec churn; `mcp_client` is 0.1.0 | second process, config churn per minor release (ADR-0006) |
| Agent runtime | **ready: Hermes (Python)** + `kumoren-runtime` | 1–2 k Python | a Gleam loop of 5–10 k lines plus re-creating skill, tool and memory behaviour and proving parity on evals | inherit Hermes bugs and pace; Gleam loop later as a second runtime (ADR-0014) |
| Policy engine (EE) | ready: Cedar as a port process | — | — | small Rust binary |

Result: our own code is **Gleam plus a thin Python layer**. Go and TypeScript
are gone. Rust and Python remain only inside third-party components we run
but do not develop (agentgateway, LiteLLM, Hermes). Rewriting the gateways in
Gleam is a false economy for a small team: it moves fast-moving protocol work
from maintained projects onto us. Independent review (two Google AI Mode
threads, one arguing for an all-Gleam stack) agreed on that and named the UI
as the one part where Gleam is plausible.

### Where Gleam is the wrong tool (and what we use instead)

| Need | Why not Gleam | What instead |
|---|---|---|
| Kubernetes API | no Gleam Kubernetes client | thin HTTP calls for the handful of verbs the hub and runner need |
| OpenTelemetry, OIDC, JWT | no mature Gleam packages | Erlang libraries via FFI with typed wrappers and runtime decoders at the boundary |
| MCP and model gateways | high-throughput protocol proxies, fast-moving specs | agentgateway (Rust), LiteLLM (Python) |
| Agent reasoning loop (v1) | an existing loop with skills ecosystem and evals | Hermes (Python) |
| Rich widgets (editor, diff, charts) | small UI component ecosystem | JavaScript web components inside Lustre |
| Hiring | niche talent pool, thinner AI-assistant support | hire BEAM/Elixir engineers; Gleam is learnable in weeks |

Exit plan: Gleam compiles to ordinary BEAM modules. If Gleam stalls, new code is
written in Elixir in the same release and supervision tree; the architecture,
images and charts do not change.

---

## 11. Data, encryption, backup

- One PostgreSQL for all platform state: registry, conversation record,
  skills metadata, schedules, queue and jobs, usage, audit, encrypted
  credentials, the snapshot chain per agent.
- One object store for workspace snapshots, job logs and artifacts, uploads and
  skill bundles. Snapshots are content-addressed and deduplicated; retention
  keeps the latest N per agent plus daily points.
- Row-level security by owner; agent pods and runners have no database access.
- Encryption: TLS in transit; disk/storage-class encryption at rest; secrets
  and tool credentials encrypted with a master key from a KMS or Kubernetes
  secret, loaded at start (no manual unseal). Per-user envelope encryption
  with crypto-shredding on offboarding is an enterprise feature.
- Residency: data stays in the customer's database and object store; in our
  cloud, a deployment per region.
- Backup: one database plus one bucket (snapshots and artifacts are already
  immutable objects). Backups are verified by automatic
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
- Runtime rollout: the next wake-up of an agent in the canary cohort (by team)
  starts the new runtime image; rollback by switching the cohort back; a pod
  drains on SIGTERM after finishing the current step and snapshots its
  workspace. Runners drain the same way; running jobs finish on the old runner.
- Eval gate (sec. 9) before a new runtime or default model reaches everyone.

---

## 13. Open core boundary

Rule: **everything one team needs is open; what is needed for scale, control
and procurement is paid.**

- Open (Apache-2.0): hub, runtime adapter, skills hub, MCP hub integration with
  vault and approvals, workspaces and memory, model gateway integration with
  basic quotas, compute plane with `kubernetes` and `local` executors, OIDC login, built-in RBAC, JSON audit stream, OTLP, eval
  runner and gates, single-node and cluster install.
- Enterprise (commercial): SCIM and offboarding automation, Cedar policies
  editable by customers, token exchange/OBO integrations, immutable audit and
  SIEM connectors, DLP/PII routing, per-user envelope encryption, chargeback,
  certified skill registry with approval, HA bundles and air-gap tooling,
  tiered data isolation, `slurm` executor and GPU reservation calendar,
  support/SLA.

Contributions under DCO. Hermes stays MIT upstream; its notice is kept.

---

## 14. MVP and later

| MVP (first 3 months) | Later |
|---|---|
| Hub with session actors, scheduler, registry, rollout | multi-region, DB per team |
| Agent pod per agent with scale-to-zero and workspace snapshots; Hermes via `kumoren-runtime` | Gleam agent loop as a second runtime behind the same contract (ADR-0014) |
| Web UI + one messenger | more messengers |
| OIDC login, Postgres RBAC, turn tokens, OAuth tool connections, offline grant | SCIM, Cedar, token exchange |
| MCP hub: agentgateway + vault + catalog + `search/describe/call` + approvals | semantic tool discovery, tool marketplace |
| Model gateway: LiteLLM core + quotas + actual-model reporting | DLP routing, chargeback |
| Conversation record and search in Postgres; Hermes memory inside the workspace snapshot | pgvector, envelope encryption |
| Compute plane: job spec, queue, quotas, `kubernetes` and `local` runners, logs and artifacts in the object store; hardened `terminal` containers, egress proxy | interactive GPU sessions, `slurm`/`ssh` executors, Kueue integration, gVisor/Kata by default |
| JSON logs, audit stream, OTLP traces and metrics, usage table | bundled ClickHouse/collector, dashboards |
| Eval format, runner, gate for platform skills and runtime upgrades | online scoring, team eval dashboards |
| Helm install with preflight; docker compose single-node | air-gap bundle, all-in-one image, managed cloud |

Not in the MVP on purpose: custom LLM or MCP proxies, Temporal/Kafka/Redis,
CRD operator, bundled IdP as a requirement, warm pod pools, several active hub
replicas, envelope encryption, multi-messenger parity.

---

## 15. Problems this design answers

Lessons from building an earlier in-house agent hub on the same agent runtime,
anonymized. Each line: what hurt → where Kumoren addresses it.

| # | What hurt | Kumoren answer |
|---|---|---|
| 1 | Quota counted in limits; a fixed per-app core plus always-on per-user agent pods exhausted CPU long before real usage | agents sleep when idle, so only awake agents hold compute; requests ≈ limits; heavy work goes to the compute plane under its own quota (sec. 1.2, 1.8, 5) |
| 2 | Every component needed its own Service; Service quota ran out first and a GitOps sync over quota rejected the whole batch | object count does not grow with apps or users (sec. 1.10, 4) |
| 3 | One ReadWriteOnce volume for all state pinned every pod to one node and was a single point of failure | state in Postgres + object store; workspaces are snapshots, not shared volumes (sec. 1.2, 11) |
| 4 | A headless browser in each agent pod caused OOM kills and forced every agent to the largest size | heavy work is a job on the compute plane; the agent pod stays small (sec. 1.8) |
| 5 | Memory server trusted a client-supplied bank id; per-user isolation impossible | server-side ownership with RLS (sec. 1.6) |
| 6 | Deleting a user left memory and runtime flags behind; a new user with the same login could inherit state | lifecycle keyed by `(iss, sub)`, one verified operation (sec. 1.1) |
| 7 | Agents wrote state outside the persistent directory; sessions lost while pod was Ready | everything persistent lives in the workspace, which is snapshotted after every turn; anything outside it is declared lost on sleep (sec. 1.2) |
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

1. **Spike (two weeks)** on the risky parts, not on mature libraries: wake-up
   time of an agent pod with snapshot restore (target: under 5 s to the first
   token at p95); Hermes unchanged behind `kumoren-runtime` (turn intake,
   checkpoint, pause/continue on a job); a runner with the `kubernetes` and
   `local` executors running the same job spec; the LiteLLM custom-auth hook in
   the MIT core. OIDC and OpenTelemetry via
   Erlang libraries get a smoke test only. If the Gleam side fails, the hub
   moves to Elixir on the same architecture.
2. **First messenger and first design partner**, which decide the channel
   adapter and the first MCP integrations.
3. **Measured numbers** for awake agents, pod memory, job volume and tokens from
   the first pilot (prompt size above all), to replace the estimates in
   section 5.
4. **Per-user metrics.** "Metrics per user and agent" are delivered as the
   `usage` table and span attributes, not as metric labels (sec. 8.2); to
   confirm with the product owner.

## 17. Hermes upstream direction

Kumoren depends on Hermes, so where upstream goes matters. State of the
`NousResearch/hermes-agent` tracker, checked 20 December 2026:

| Issue | State | What it says for us |
|---|---|---|
| [#99986](https://github.com/NousResearch/hermes-agent/issues/99986) Isolated agent runtimes behind gateway profile routing | open | upstream discusses the same split we use: a gateway routes to isolated runtimes |
| [#34352](https://github.com/NousResearch/hermes-agent/issues/34352) Solving the multi-tenant Hermes problem | open | multi-tenancy inside one Hermes process is not solved upstream; we do not wait for it |
| [#527](https://github.com/NousResearch/hermes-agent/issues/527) Gateway permission tiers (RBAC) | open | messenger-level roles only; platform RBAC stays in the hub |
| [#78802](https://github.com/NousResearch/hermes-agent/issues/78802) Principal-to-profile authorization for multiplexed gateways | closed, not planned | upstream will not own identity-to-agent mapping; the hub owns it |
| [#68559](https://github.com/NousResearch/hermes-agent/issues/68559) Multiplexed gateway ignores routed profile terminal backend | closed, fixed | per-profile backends inside one process leaked |
| [#72348](https://github.com/NousResearch/hermes-agent/issues/72348) Discord allow/deny gates process-global under multiplexing | closed, fixed | same class of leak; another reason for one process per agent |

Reading: upstream Hermes is a single-user agent growing a multi-profile
gateway, not a multi-tenant platform. Isolation bugs in the multiplexed gateway
were fixed one by one, and identity mapping was declined. Hermes's hosted
offering is reported to give each user a separate machine (not verified from
primary sources, not used as an argument). This supports the decisions above:
one agent pod per agent (ADR-0001), Hermes unchanged behind `kumoren-runtime`
(ADR-0014), identity, access and scheduling in the hub. If #99986 lands with a
stable runtime-routing contract, `kumoren-runtime` implements it instead of our
own channel adapter.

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
