# Kumoren architecture

[Agent Planner, Schedules, Kumoren Workspace and Team board](spec/19-workspace.md)
answer different questions: one agent’s private queue, all authorized crons, parallel
project sessions and shared assignments respectively. Workspace opens through the Hub;
it is neither a filesystem nor a second scheduler. [Orca](https://orca.dev/) informs
session UX only; Multica informs the Team board only.

[ADR-0038](adr/0038-module-contracts.md) governs both planes. Each bounded context
owns its data. Organize changes by scenario (vertical slices), call only public typed
Gleam contracts or versioned events, and keep SDKs behind local ports where dependencies
vary. Never import another context’s implementation or query its tables. MemoryPort
uses Hindsight first; model and compute adapters are replaceable under the same tests.
No shared business layer, cyclic imports, per-module database or microservice requirement.

Status: design draft, December 2026. Nothing here is implemented yet.
The binding short version is the [specification](spec/README.md); reference
platforms are compared in [references.md](references.md).
Decisions are recorded in [`docs/adr/`](adr/README.md); the diagram is
[`docs/architecture.html`](architecture.html) (interactive; static copy below,
source `architecture.archify.json`).

![Kumoren modules and boundaries](architecture.svg)

Kumoren is an open-source platform that gives every employee of a company a
personal AI agent with memory, plus shared team agents, on the company's own
infrastructure. Its sole runtime is Kumoren Engine, built in Gleam on BEAM
OTP from v1. [Hermes Agent](https://github.com/NousResearch/hermes-agent)
is a historical functional reference, not a dependency. Kumoren is
fully open source (Apache-2.0, no enterprise edition): any company installs and
runs it without us, and every dependency is self-hostable and replaceable
([ADR-0021](adr/0021-fully-open-source.md)).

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

Explicit interfaces isolate modules. Only optional modules can be switched
off; the control plane, Engine and enforcement boundaries are mandatory.

---

## 1. System elements

```
 CONTROL PLANE                                                       COMPUTE PLANE
 channels ─► hub (Gleam/BEAM) ─► agent pod per awake agent ──job──► executors (Gleam)
 web, chat   sessions, access,   agent: Kumoren Engine              executors:
 messengers  skills, schedules,  terminal: light commands            kubernetes | local
             job queue, quotas      │          │                     (slurm, ssh later)
                                    ▼          ▼                     CPU / GPU pools
                                  model      MCP hub
                                  gateway    (tools)
   memory: working files in the snapshot + Hindsight banks + governed knowledge
   tasks: boards where assignees are people or agents
   state: PostgreSQL + object store (workspace snapshots, job logs, artifacts)
   telemetry: OpenTelemetry
```

The **control plane** decides: who the user is, which agent handles a message,
which skills, tools, models and credentials it may use, what it remembers, what
runs next. The **compute plane** executes heavy work it is given: builds, test
suites, data processing, model training, long scripts. It knows nothing about
conversations, skills or memory ([ADR-0013](adr/0013-control-and-compute-planes.md)).

### 1.1 Hub (control plane)

The hub is the control plane. Gleam on BEAM catches type and exhaustiveness
errors in agent-written code before execution; `gleam_otp` supervises actors.
Wisp/Mist serves HTTP and SSE (see [ADR-0018](adr/0018-hub-and-ui-elixir-liveview.md)).
The web UI is built independently as the
separate SPA `kumoren-ui` on Vue 3, Nuxt and Pinia, talking to the hub only
through `/api/v1` and a multiplexed SSE stream
([ADR-0036](adr/0036-web-ui-vue-nuxt-pinia.md),
[spec chapter 17](spec/17-web-ui.md)).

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
- **Scheduler.** Scheduled agent jobs and background work run from Oban
  queues in the same PostgreSQL. Nothing keeps a pod awake at night to run a
  cron.
  Oban OSS is the only durable queue. In a thin Elixir bridge `Oban.Worker`
  passes `Dynamic` to Gleam for decoding to `Result` before dispatch. Reject
  invalid payloads; retry transient failures within bounds. Fence domain writes
  by epoch, operation identity and expected state even on redelivery.
- **Registry and lifecycle.** Users, teams, agent profiles, versions,
  enrollment, export and deletion of a user are single hub operations keyed by
  the stable identity `(issuer, subject)`, never by login name.
- **Rollout of runtime versions.** The hub knows which runtime image and
  protocol version every turn used. The runtime image is a hub setting: one
  global image plus an optional per-team pin, which is the canary; agents pick
  it up on their next wake, and rollback is moving the pin back
  ([ADR-0019](adr/0019-review-items-and-v1-guards.md)).
- **Admin API and UI backend.** Everything an admin does in the UI is an API
  call to the hub; the API is the product surface for automation.

### 1.2 Agent runtime: a sleeping pod per agent

Every personal or team agent gets an **agent pod** running Kumoren Engine.
Its workspace includes private `KUMOREN_HOME=/home/agent/.kumoren` (working
memory and skill data), plus working files, installed user-space
packages (`uv`, `npm`, `cargo` caches) and repositories.
[ADR-0001](adr/0001-control-plane-and-runtime-boundary.md) records the choice,
and [ADR-0014](adr/0014-agent-runtime-hermes-python.md) covers the Engine.

- Two containers: `agent` (the Engine OTP release;
  holds the short-lived turn token) and `terminal` (a shell for light commands:
  file edits, `git`, search, short scripts; no token; small CPU/RAM limit and a
  per-command timeout). Only work data is shared. The terminal cannot access
  private home, trusted configuration or skills. Egress goes through the proxy.
- **Scale to zero.** After 10–15 minutes with no turn, no interactive session
  and no running foreground process, the hub stops the pod. In v1 the
  workspace is saved as two archives: eligible home data as one `tar.zst` at every
  turn end (small, and consistent because the Engine is idle), and the rest of the
  workspace on sleep and on explicit save, both under a size limit.
  Content-addressed deduplication and lazy restore come after the wake-up
  measurements show the need ([ADR-0019](adr/0019-review-items-and-v1-guards.md)). A message, a scheduled job or a finished compute job wakes the pod; the
  hub restores a filtered view of the latest committed generation. Target: ≤10 s at p95 for workspaces under
  2 GB; the web UI wakes the pod when the user opens a chat.
- What does not survive sleep: running processes, open sockets, anything
  outside the workspace (system packages belong in the image). A background
  process keeps the pod awake for at most 2 hours without a turn; longer work
  is a job (section 1.8).
- `kumoren-runtime` owns the Engine loop, Runtime API client, gateway clients,
  terminal backend and `compute` tools. Trusted `config.yaml` is mounted
  read-only. Skills are data, not executable code. SQLite `state.db` is a
  disposable local cache; neither cache nor config is restored from archives.
- A stateless worker pool saves compute (section 5) but loses workspace
  continuity and background processes. Keep one sleeping pod per agent, not
  a second chat engine ([ADR-0019](adr/0019-review-items-and-v1-guards.md)).

The hub ↔ Engine contract is described in section 6.

### 1.3 Skills hub

A versioned registry of `SKILL.md` bundles with three levels (part of the
hub registry modelled on Nacos' AI registry: immutable versions, movable
labels, owner and lifecycle on every record,
[ADR-0016](adr/0016-registry-in-hub-postgres.md)):
**platform → team → personal**. A lower level can add skills and override by
name; a platform admin can pin or forbid skills.

- Storage: metadata and versions in PostgreSQL, bundle files in the object
  store, addressed by SHA-256 digest; at wake pods fetch verified bundles
  through the hub, never from storage directly.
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
- External MCP clients (IDEs, coding agents) connect by URL. v1: a client
  registered once in the company IdP, or a personal access token issued by the
  hub; agentgateway validates the JWT. Later the MCP hub becomes an OAuth 2.1
  authorization server with dynamic client registration, so "paste link →
  sign in → it works" ([ADR-0019](adr/0019-review-items-and-v1-guards.md)).
- Tool output is excerpted in the MCP hub before it reaches the model
  (default 16 KB); the full result is stored as an artifact the agent can page
  through after a fresh ACL check.

### 1.5 Access layer

Identity, authorization and delegation; see section 7 and
[ADR-0005](adr/0005-access-layer-and-policy-engine.md).

### 1.6 Memory

Memory is a layer of its own, with three levels (personal, team,
organisation) and two carriers: working files in `KUMOREN_HOME` (inside the
workspace snapshot) and Hindsight banks behind the hub, plus governed
organisation knowledge modelled on Unity Ontology. Section 18 and
[ADR-0020](adr/0020-memory-layer.md) describe it in detail. The hub also keeps
what the platform itself needs in PostgreSQL with row-level security by owner:
the conversation record shown in the UI, a search index over it, and the
snapshot chain per agent. The server decides which workspace and which memory
banks a pod gets; a client never chooses them by id.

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
  the Engine. There is no default model or automatic fallback. The user
  selects an allowed model and can request a switch for the next turn;
  the hub rechecks availability, capabilities, ACLs and budget.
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
grants: [hub:input-01/read, model-gateway, mcp:jira.read]   # names, not values
egress: [pypi.org, files.pythonhosted.org]
queue: default
priority: normal
idempotency_key: 2f1e…
```

- **Credentials for the job's lifetime.** At admission the hub checks each
  grant against the user's or team's policy and mints scoped tokens that expire
  by the deadline: authenticated exact-object Hub handles for PUT or GET, a model gateway
  token with its own budget, an MCP token for named tools. The runner mounts
  them as files. Protected reads require live hub authorization. Revoke job tokens at exit;
  handles expire no later than the deadline. Neither appears in the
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
- **Runners pull work** like GitLab Runner (target design; in v1 the
  `kubernetes` and `local` executors are modules of the hub release and there is
  no separate runner protocol, [ADR-0019](adr/0019-review-items-and-v1-guards.md)): a runner registers with a token
  and its capabilities (executor, architecture, GPU classes, tags) and leases
  jobs from the hub queue, so it can live in another cluster, network zone or on
  GPU servers outside Kubernetes. Executors: `kubernetes` (one Job pod per job
  in the compute namespace; Kueue for GPU fair sharing if the cluster already
  has it), `local` (rootless Podman/Docker on the same host, cgroup limits,
  GPUs through CDI), later `slurm` (via `slurmrestd`) and `ssh`. The spec, API,
  artifact layout and agent tools are the same for every executor, so
  single-machine mode is the same contract with the `local` executor.
- **Oban queues jobs; hub tables enforce quotas**: per-team concurrent CPU and memory,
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

### 1.12 Guards on every turn

Added after external review ([ADR-0019](adr/0019-review-items-and-v1-guards.md)):

- **Workspace limits.** A hard size limit per workspace (preset, e.g. 5 GB)
  and a "reset workspace, keep memory" action that keeps `KUMOREN_HOME` and
  drops working files.
- **Tool output** truncated in the MCP hub (1.4).
- **Fuses.** Per-turn limits on tokens and money at the model gateway, on top
  of daily quotas; a turn that hits the fuse ends with a clear message.
- **Provider overload.** 429 and `Retry-After` from a provider are queued at
  the model gateway with a bounded wait and shown in the UI ("model busy,
  retrying in N s"), not surfaced as agent errors.
- **Stuck turns.** A turn timeout (default 15 minutes of model and tool time;
  waiting for jobs and approvals does not count), a reaper for turns whose
  heartbeat stopped, and "Force reset session" in the UI.
- **Outbound data.** Arguments of outgoing tool calls are scanned for secrets
  and personal data. A turn that read untrusted input (web, mail, external
  tickets, outside documents) is tainted; in a tainted turn every external
  write needs approval, and memory proposals carry a visible mark.
- **Settings the agent changes about itself** follow `deny < confirm < allow`:
  loosening security or raising spend asks the user, tightening never asks; the
  agent never reads secrets and never approves its own request (Telegram
  Dictator, [references](references.md#13-telegram-dictator-wrapping-hermes-safely)).
- **Approvals** come as `approval.request` events in the turn stream; the
  card offers `once`, bounded `session` or `deny`; timeout denies. `always`
  is a separately managed grant. Authorization consumes `once`, even if
  leadership changes before dispatch. Require fresh approval before retry;
  reauthorize live session or managed grants. Reconcile lost responses first:
  only bounded keyed (same key) or natural retries can proceed on unknown;
  unsafe unknowns require human resolution. Revocation blocks execution,
  changed arguments require a new operation. Count attempts apart from effects.
- **Restarts only when idle.** Changes that need an Engine restart are applied
  when no turn and no background process runs; concurrent requests share one
  restart.

### 1.13 Task workspace

A hub module where people and agents work on one board: tasks with an assignee
that is a user, a personal agent or a team agent, a human accountable owner,
statuses, review by a human before an agent's work is done, links to agent
turns and compute jobs, and scheduled triggers. Agents use it through the
`tasks` MCP server, people through the UI and messengers. Ideas from Multica,
no code from it (licence conditions); an adapter to an existing tracker later.
Section 19 and [ADR-0017](adr/0017-task-workspace.md).

---

## 2. Modules and interfaces

Every element is a module with an explicit interface. "Off" means the platform
still starts and works with reduced capability.

| Module | Interface (contract) | Default implementation | Replaceable by | When switched off |
|---|---|---|---|---|
| Hub core | REST/JSON admin API, internal turn API, usage events API | Gleam/BEAM (Wisp/Mist, Ecto SQL/Postgrex, Oban OSS) | — (the core) | — |
| Access | OIDC login; `Authorizer.check(principal, action, resource, context)`; turn tokens (JWT) | built-in OIDC client + Postgres RBAC | Cedar engine (optional), external IdP broker | — (required) |
| Agent runtime | turn intake + event stream + checkpoints (sec. 6) | Kumoren Engine in one pod per agent | — | — (required) |
| Skills hub | `resolve(agent) → [bundle digest]`, bundle fetch by digest | Postgres + object store | Git/OCI source | agents use only built-in skills |
| MCP hub | MCP Streamable HTTP; `search/describe/call`; credential API | agentgateway + our catalog/vault | any MCP gateway honoring turn tokens | only built-in tools |
| Workspace | workspace snapshots (save, restore, export, delete) | object-store archives + Postgres index with RLS | PVC per agent | session-only agents |
| Memory | hub memory API (`prefetch`, `retain`, `propose`, `forget`, `export`); `knowledge` MCP server | Hindsight behind the hub + governed pages in Postgres (ADR-0020) | Mem0 or own pgvector layer | Engine working memory only |
| Registry | resources, immutable versions, labels; resolved bundle by digest | hub tables (ADR-0016) | Git/OCI source | built-in skills only |
| Task workspace | `tasks` MCP server, REST API, board UI | hub module (ADR-0017) | adapter to an external tracker | no boards |
| Model gateway | OpenAI-compatible HTTP + usage events to the hub | LiteLLM (MIT core) + Kumoren auth/quota hook | Envoy-based AI gateway, own thin proxy | — (required) |
| Compute plane | job spec `kumoren.dev/job/v1`; runner protocol (register, lease, events, artifacts) later ([ADR-0019](adr/0019-review-items-and-v1-guards.md)) | `kubernetes` / `local` executors in the hub release | `slurm`, `ssh` executors; external batch systems via MCP | heavy work refused; light commands only in the `terminal` container |
| Observability | OTLP export, JSON logs on stdout, audit events | OTel SDKs + optional bundled collector | any OTLP backend | no export; usage and audit tables remain |
| Evals | eval dataset format, `run(suite, target) → report` | eval suites run as compute jobs with the runtime image | external eval tool via OTLP/SDK | publish gates disabled |
| Channels | `Channel` adapter (inbound event → hub message, outbound render) | web UI + one messenger | more adapters | web UI only |
| Object store | `ObjectStore` (hub-only current and scoped version operations) | S3 API | another versioned S3-compatible store | — (required) |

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
| Compute plane | hub `kubernetes` executor launching Jobs in a compute namespace (or other clusters, GPU hosts) | hub `local` executor: rootless Podman, cgroup limits, GPUs through CDI; the hub never gets the Docker socket |
| Isolation of code execution | hardened `terminal` containers and job pods, NetworkPolicy default-deny + egress proxy, optional gVisor/Kata | rootless containers on an internal network + egress proxy, optional `runsc` |
| Isolation of data | Postgres RLS by owner; optional DB per team | Postgres RLS by owner |
| Database | external HA PostgreSQL (recommended) or bundled CloudNativePG | bundled PostgreSQL in a container/volume |
| Object store | customer S3-compatible storage (recommended) or bundled S3 server; workspace snapshots, job logs, artifacts | bundled SeaweedFS on a local volume |
| Secrets | Kubernetes Secrets or external secret store, master key from KMS/secret | file/env master key |
| Telemetry | OTLP to the customer's backend; optional bundled collector + ClickHouse; nothing sent anywhere by default | JSON logs on stdout, usage/audit tables, optional OTLP |
| HA / upgrades | standby hub, rolling Helm upgrade, per-team runtime pin, executors drain | stop → migrate → start |
| Practical scale | ~1,000 users per install (tested target), more by scaling Postgres | ~50–100 users, limited by one host's CPU/RAM/IOPS |

Why not SQLite for hub state or "one static binary" for single-node:

- SQLite would mean two SQL dialects, two migration paths and write-lock
  contention once tens of users stream turns at the same time. The
  single-node mode is supposed to be the same product, so it uses PostgreSQL.
- The platform is separate BEAM releases (hub with executors and Engine) plus off-the-shelf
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
| **Sleeping pod + object-store snapshots (chosen)** | 100–170 pods: 50–85 vCPU, 110–190 GB → 4–6 nodes at peak, 1–2 at night | retained archive GB × $0.02 + requests | **~$800–1,300 compute** + storage | directory yes; processes until sleep |
| Sleeping pod + PVC per user | as above | 20 TB block → $2,000 | ~$2,800–3,300 | directory yes; processes until sleep |
| Stateless worker pool + sandbox per turn | 10–12 workers + sandboxes: ~20 vCPU, 24 GB → 1 node | object store only | ~$200 | no |

Compare compute separately from storage. Always-on pods reserve capacity for
all users; sleeping pods use capacity for awake agents only. Budget for every
retained `home` and `work` version and requests, with no v1 deduplication or
lazy-restore discount. The stateless pool is a cost comparator, not an alternate
chat engine. See [chapter 14](spec/14-performance-and-quality.md) for sizing.
Namespace quota is not a constraint in this comparison: it is sized by the
install preset.

| Component | Sizing for 1,000 users |
|---|---|
| Agent pods | 100–170 at peak × 0.5 vCPU / 1.1 GB → 50–85 vCPU, 110–190 GB (autoscaled nodes) |
| Hub | 1 active + 1 standby × 1 vCPU, 1–2 GB |
| PostgreSQL + pooler | ~16 GB RAM; 50–70 GB of data per year (history, index, audit, jobs) |
| Object store | retained snapshot generations at measured archive sizes + 100–200 GB per year of uploads, artifacts, skill bundles + job logs with retention |
| Gateways (model, MCP, egress) | ~4–8 GB in total |
| Compute plane (CPU) | 40–60 vCPU, 160–240 GB at peak, autoscaled to near zero; GPU pool per customer |

**Bottlenecks, in order:**

1. **Model throughput and time-to-first-token.** 20–40 concurrent turns ×
   3–8 calls each with long prompts. Mitigation: prefix/prompt caching for the
   shared system prompt and tool descriptions, small curated tool profiles,
   quotas.
2. **Morning burst of wake-ups.** Hundreds of pods start around 09:00: image
   pulls and snapshot restores. Mitigation: images pre-pulled on nodes,
   bounded concurrent hub verification and filtering of snapshot views,
   wake-up when the chat opens, a cap on concurrent wake-ups per node.
3. **Database connections.** Agent pods and runners never talk to PostgreSQL;
   they go through the hub API. Pool routine SQL but keep dedicated direct
   connections for leadership and LISTEN outside transaction pooling.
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

<a id="6-hub--python-boundary"></a>

## 6. Hub ↔ Kumoren Engine boundary

**The hub (Gleam on BEAM) owns everything that must be correct under concurrency and
must not crash together with an agent:** sessions and their ordering,
scheduling, access decisions, quotas, credential references, registry, the job
queue and runners, audit.

**Kumoren Engine** runs the loop in its own pod. The model chooses strategy,
working context and which result excerpts to revisit. The platform preserves
full results separately behind ACL checks and enforces immutable audit, budget,
approvals and checkpoints even when the model compacts or drops context.

Contract (versioned, `runtime_api: v1`):

1. **Turn intake.** The hub wakes the agent pod if needed. The Runtime API client
   of `kumoren-runtime` in the pod long-polls `POST /v1/turns:next` for *its*
   agent and gets: `turn_id`, profile version, hub epoch, skill bundle
   digests, the new input (or the continuation point and its payload: an
   approval or a job result), tool profile id, the memory banks it may use and
   a **turn token** (JWT, 1–5 min, see sec. 7).
2. **Heartbeat.** While the turn runs, the pod refreshes the turn token every
   ~30 s, so a long turn never outlives its token.
3. **Work.** the Engine calls the model gateway and the MCP hub with the token;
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
6. **Turn end.** The Engine submits home data through the hub. Save work on
   sleep or explicit save. Commit a generation only with both verified archive
   references; preserve the previous generation on failure.
7. **Cancel.** The hub can cancel a turn (user pressed stop, agent deleted,
   epoch changed); the pod stops at the next step boundary.

Rules:

- Agent pods and runners never connect to PostgreSQL and never hold
  credentials for tools.
- Contract changes are additive within a major version; the hub can talk to
  N and N-1 runtimes during a rollout.
- Separate OTP releases and pods isolate Engine failures from the hub. No
  Python adapter, alternate loop, fork, third-party hooks or plugins, or
  self-update. Pin signed images and gate each rollout on evals (sec. 9).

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
| SCIM provisioning | In Kumoren (Apache-2.0), after v1. v1 maps IdP group claims to teams at login and uses short sessions so a disabled account loses access quickly. |

Identity key: `(issuer, subject)`. Login names and e-mails are attributes.

### 7.2 What the agent may do on the human's behalf (delegation)

| Option | Verdict |
|---|---|
| Agent holds the user's raw credentials (password, long-lived token) in its files/env | **Rejected.** The agent process can read them; text-matching guards are not a boundary. |
| Per-tool OAuth authorization-code flow; refresh tokens encrypted in the MCP hub vault; gateway injects the access token per call | **v1 default** for personal tools. |
| Team service credentials stored in the MCP hub vault, usable only by team agents | **v1 default** for team tools. |
| Token exchange (RFC 8693) with `act` claim at the IdP | **Later**, where the IdP and the downstream APIs support it. Few downstream APIs understand it today. |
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
carried in the turn token. **Cedar** is an optional policy language behind the
same `Authorizer` interface (a port process next to the hub, a native library
in the gateways), so customers can review and write policies.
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
- Later: hash-chained audit, WORM export to object storage, SIEM
  connectors.

### 8.2 Metrics (OpenTelemetry)

| Metric | Type | Labels (bounded) |
|---|---|---|
| `kumoren_agent_turns_total` | counter | agent_kind, skill, status |
| `kumoren_agent_turn_duration_seconds` | histogram (with exemplars → trace) | agent_kind, status |
| `kumoren_llm_ttft_seconds` | histogram | model, provider |
| `kumoren_llm_tokens_total` | counter | model, provider, token_type (input/output/cache_read/cache_write) |
| `kumoren_llm_switches_total` | counter | from_model, to_model, reason |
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
and tool-call events from the gateways (optionally the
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
optional cluster bundle offers an OTel collector with PII scrubbing and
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
  platform model route changes, and when the Engine version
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

The project specification lists every technology with its licence and the
rejected options ([spec, section 1](spec/README.md#1-technologies)). See the
[stack comparison](references.md#3-hub-and-ui-stack-candidates) and
[ADR-0018](adr/0018-hub-and-ui-elixir-liveview.md).

| Layer | Choice | Rejected alternatives |
|---|---|---|
| Hub language | **Gleam on BEAM OTP**, `gleam_otp` | Elixir application shell, Python control plane |
| Web framework | **Wisp/Mist** for HTTP, OpenAPI `/api/v1` and SSE | server-rendered UI |
| Web UI | **`kumoren-ui`**: TypeScript, Vue 3, Nuxt (SPA, `ssr: false`), Pinia, Nuxt UI ([ADR-0036](adr/0036-web-ui-vue-nuxt-pinia.md)) | Phoenix LiveView (UI part of ADR-0018, superseded), Lustre, React/Next.js, Svelte/SvelteKit, HTMX |
| PostgreSQL access | **Ecto SQL/Postgrex** via thin Elixir FFI | parallel drivers, split transactions |
| Queue and scheduler | **Oban** (open-source edition) on PostgreSQL, also for compute jobs | own `SKIP LOCKED` queue, Temporal, Redis/NATS (another stateful system on-prem) |
| OIDC / JWT | `oidcc`, `jose` | writing OIDC/JWT ourselves |
| Telemetry in hub | `opentelemetry` SDK | — |
| Kubernetes | Kubernetes HTTP API with watches, namespace-scoped | CRD operator (ADR-0011) |
| Compute executors | modules of the hub release, `kubernetes` and `local` ([ADR-0013](adr/0013-control-and-compute-planes.md)) | Argo/Kubeflow as core, Ray as scheduler, Slurm as a requirement |
| Agent runtime | Kumoren Engine on Gleam/OTP ([ADR-0014](adr/0014-agent-runtime-hermes-python.md)) | external runtime adapter, second engine |
| Memory | Hindsight behind the hub ([ADR-0020](adr/0020-memory-layer.md)) | Mem0, Graphiti, Letta, own pgvector layer |
| Model gateway | LiteLLM MIT core behind own quota layer | LiteLLM enterprise directory, SaaS-first gateways, own full gateway |
| MCP data plane | agentgateway ([ADR-0006](adr/0006-mcp-hub.md)) | own MCP proxy, ContextForge |
| Database | PostgreSQL 16+ with pgvector, CloudNativePG when bundled | SQLite, DB per user, separate vector DB |
| Object store | customer S3; SeaweedFS bundled for pilots | bundling AGPL stores |
| Installer / preflight | mode of the hub image ([ADR-0011](adr/0011-install-helm-without-operator.md)) | Go single binary |

See [Gleam dependencies and exact versions](spec/gleam-probe.md) and the
[Oban bridge probe](spec/oban-probe.md). Ecto SQL/Postgrex is the only hub
DB bridge. Parameterized SQL and `Oban.insert` run in one `Repo.transaction`
on the same Repo in the same process; roll back both on either error.

## 11. Data, encryption, backup

- One PostgreSQL database (`hub` and `oban` schemas) for control state: registry, conversation record,
  skills metadata, schedules, queue and jobs, usage, audit, encrypted
  credentials, the snapshot chain per agent. Hindsight has its own database.
- One object store for workspace snapshots, job logs and artifacts, uploads and
  skill bundles. Snapshots have verified digests; retention
  keeps the latest N per agent plus daily points.
  Only the hub accesses S3. Normal credentials grant no historical access.
  Scope restore (`ListBucketVersions`, `GetObjectVersion`) and purge
  (`ListBucketVersions`, `DeleteObjectVersion`) to approved prefixes and keys.
  A separate hub probe role exercises both and current-object operations only
  on a test prefix: write twice, read the previous version, delete both by ID,
  check for residual versions and markers, report each denied action.
- Before pod delivery the trusted hub verifies the original signed manifest,
  generation, digests and provenance. Exclude revoked sessions and derivatives,
  audit exclusions and sign a new view binding source manifest digest, generation,
  agent, exclusions and output digests. Recheck ACLs at delivery even for old
  handles; unknown denies. Never send original archives to the pod. Verify the
  signed view before unpacking; stale or unverifiable views fail closed.
- Row-level security by owner; agent pods and runners have no database access.
- Encryption: TLS in transit; disk/storage-class encryption at rest; secrets
  and tool credentials encrypted with a master key from a KMS or Kubernetes
  secret, loaded at start (no manual unseal). Per-user envelope encryption
  with crypto-shredding on offboarding is planned.
- Residency: data stays in the customer's database and object store; in our
  cloud, a deployment per region.
- Backup: both databases plus one bucket (snapshots and artifacts are already
  immutable objects). Backups are verified by automatic
  restore into a scratch instance, not by the job exit code. Restore drills
  are a built-in admin operation. Restore always runs before the first new
  backup after an incident.
- Tiered isolation for regulated customers (later): database per team, or a
  dedicated database for a group of users, chosen per tenant by the hub's
  directory; the runtime sees no difference.

---

## 12. Upgrades

- One platform version = one set of images and one chart. Runtime image
  versions are chosen by the hub, not by hand-edited values.
- Database migrations are a separate step with retries and follow
  expand → migrate → contract; readiness stays red until the schema is at the
  expected version.
- Hub, gateways and UI: rolling Helm upgrade.
- Runtime rollout: the next wake-up of an agent of a team pinned to the new
  runtime image starts it; rollback by moving the pin back; a pod
  drains on SIGTERM after finishing the current step and snapshots its
  workspace. Executors drain the same way; running jobs finish on the old release.
- Eval gate (sec. 9) before a new runtime or model route reaches everyone.

---

## 13. Open source, no enterprise edition

Kumoren is fully open source under Apache-2.0, contributions under DCO, with no
enterprise edition and no licence key ([ADR-0021](adr/0021-fully-open-source.md),
superseding the open-core ADR-0012). Every dependency must pass one test: an
outside company can install and run it itself, for free, without the vendor
and without us. Bundled components are Apache-2.0, MIT, BSD, MPL or PostgreSQL
licensed; BSL, SSPL, ELv2, "Apache plus conditions" and AGPL components are not
bundled. Nothing is sent home by default. Carry notices for shipped dependencies.

---

## 14. MVP and later

| MVP (first 3 months) | Later |
|---|---|
| Hub (Gleam) with session actors, Oban scheduler, registry, task workspace, rollout by per-team pin | multi-region, DB per team |
| Agent pod per agent with scale-to-zero and two-archive snapshots; Kumoren Engine; guards (1.12) | snapshot deduplication and lazy restore |
| Web UI (`kumoren-ui`, Vue/Nuxt/Pinia) + one messenger | more messengers |
| OIDC login, Postgres RBAC, turn tokens, OAuth tool connections, offline grant | SCIM, Cedar, token exchange |
| MCP hub: agentgateway + vault + catalog + `search/describe/call` + approvals + output truncation; static IdP client or PAT for external clients | dynamic client registration, semantic tool discovery |
| Model gateway: LiteLLM core + quotas + actual-model reporting | DLP routing, chargeback |
| Conversation record and search in Postgres; Engine working memory inside the snapshot; Hindsight personal and team banks; promotion queue; `knowledge` MCP server with organisation pages | connectors beyond Markdown/git, citation metrics and gap queue, RDF/OWL export, envelope encryption |
| Compute plane: job spec, Oban queue, quotas, `kubernetes` and `local` executors in the hub release, logs and artifacts in the object store; hardened `terminal` containers, egress proxy | pull runners in other networks, interactive GPU sessions, `slurm`/`ssh` executors, Kueue integration, gVisor/Kata by default |
| JSON logs, audit stream, OTLP traces and metrics, usage table | bundled ClickHouse/collector, dashboards |
| Eval format, runner, gate for platform skills and runtime upgrades | online scoring, team eval dashboards |
| Helm install with preflight; docker compose single-node | air-gap bundle, all-in-one image |

Not in the MVP on purpose: custom LLM or MCP proxies, Temporal/Kafka/Redis,
CRD operator, bundled IdP as a requirement, warm pod pools, several active hub
replicas, envelope encryption, multi-messenger parity, runner protocol,
dynamic client registration, automatic promotion of memory.

---

## 15. Problems this design answers

Lessons from building an earlier in-house agent hub,
anonymized. Each line: what hurt → where Kumoren addresses it.

| # | What hurt | Kumoren answer |
|---|---|---|
| 1 | Quota counted in limits; a fixed per-app core plus always-on per-user agent pods exhausted CPU long before real usage | agents sleep when idle, so only awake agents hold compute; requests ≈ limits; heavy work goes to the compute plane under its own quota (sec. 1.2, 1.8, 5) |
| 2 | Every component needed its own Service; Service quota ran out first and a GitOps sync over quota rejected the whole batch | object count does not grow with apps or users (sec. 1.10, 4) |
| 3 | One ReadWriteOnce volume for all state pinned every pod to one node and was a single point of failure | state in Postgres + object store; workspaces are snapshots, not shared volumes (sec. 1.2, 11) |
| 4 | A headless browser in each agent pod caused OOM kills and forced every agent to the largest size | heavy work is a job on the compute plane; the agent pod stays small (sec. 1.8) |
| 5 | Memory server trusted a client-supplied bank id; per-user isolation impossible | the hub resolves banks from the turn token; Hindsight accepts only hub-signed claims (sec. 18.3) |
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
| 18 | External MCP clients could not self-register; manual tokens | v1: client registered once in the IdP or a hub-issued PAT; OAuth 2.1 with dynamic registration later (sec. 1.4, ADR-0019) |
| 19 | Tool access needed manual IdP groups; new teams saw an empty catalog | default tool profile for everyone; policies for the rest (sec. 7.3) |
| 20 | App and agent image tags drifted | one signed distribution manifest, runtime image chosen by the hub (sec. 12) |
| 21 | A release spanned three repos and a GitOps chain; merge order broke reconciliation | rollout is a hub function; GitOps optional (sec. 1.1, 12) |
| 22 | Each update of a shared service needed a cluster-admin change | cluster admin involved once (sec. 4) |
| 23 | Runtime ownership model reversed within days | boundary fixed in ADR-0001 before code |
| 24 | Nightly backup failed silently for days; job status proved nothing | backup verified by restore (sec. 11) |
| 25 | Losing the shared volume meant new keys and every user re-linking credentials; restore never rehearsed | both databases and versioned objects backed up, keys wrapped by KMS, restore drills (sec. 11) |
| 26 | Empty catalog after first login | working default agent on first sign-in (sec. 7.3) |
| 27 | Onboarding a team took a long manual guide, IdP and DNS changes, cluster permissions | a team is a record in the hub (sec. 1.10) |
| 28 | Hundreds of tools, mostly unused, many destructive; full schemas in search ate most tool context | curated profiles, `search/describe/call`, destructive hidden (sec. 1.4) |
| 29 | Ready status, redirects and empty crash logs hid failed rollouts; tracing bolted on late | readiness by dependencies, digest visible, OTel from day one (sec. 4, 8) |
| 30 | Model listings showed uncallable models; silent fallback; per-user keys and quotas added late | probed availability, user-requested switches, quotas and BYOK (sec. 1.7) |
| 31 | Egress allow-lists by CIDR missed real endpoints; failures only at runtime | egress by name with preflight resolution (sec. 4) |

---

## 16. Open questions

1. **Spike (two weeks)** on the risky parts, not on mature libraries: wake-up
   time of an agent pod with snapshot restore (target: p95 ≤ 10 s, sec. 1.2); Engine replay
   ([historical reference](spec/hermes-probe.md);
   verify durable handoff and job continuation end to end); the `kubernetes` and
   `local` executors running the same job spec; the LiteLLM custom-auth hook in
   the MIT core; the three-day backend measurements (ADR-0018: OIDC, pod
   watch, token stream over SSE, reconnect without re-sending an approval,
   5,000 log lines); Hindsight against a
   minimal pgvector baseline on 50 recall questions (ADR-0020). The wake-up
   test uses 20 parallel wake-ups with a real 1.5 GB workspace of many files
   and checks the SLO, it is not a fork between pool and pod (ADR-0019).
2. **First integrations.** Validate the Mattermost adapter and MCP tools with the pilot team.
3. **Measured numbers** for awake agents, pod memory, job volume and tokens from
   the first pilot (prompt size above all), to replace the estimates in
   section 5.
4. The [scope decisions](spec/01-scope.md) fix the pilot team, Mattermost and the backend.
   The three-day slice measures performance and recovery only.
5. **Per-user metrics.** "Metrics per user and agent" are delivered as the
   `usage` table and span attributes, not as metric labels (sec. 8.2); to
   confirm with the product owner.

## 17. Hermes upstream direction

Historical functional reference only. State of the
`NousResearch/hermes-agent` tracker, checked 20 December 2026:

| Issue | State | What it says for us |
|---|---|---|
| [#99986](https://github.com/NousResearch/hermes-agent/issues/99986) Isolated agent runtimes behind gateway profile routing | open | upstream discusses the same split we use: a gateway routes to isolated runtimes |
| [#34352](https://github.com/NousResearch/hermes-agent/issues/34352) Solving the multi-tenant Hermes problem | open | multi-tenancy inside one Hermes process is not solved upstream; we do not wait for it |
| [#527](https://github.com/NousResearch/hermes-agent/issues/527) Gateway permission tiers (RBAC) | open | messenger-level roles only; platform RBAC stays in the hub |
| [#78802](https://github.com/NousResearch/hermes-agent/issues/78802) Principal-to-profile authorization for multiplexed gateways | closed, not planned | upstream will not own identity-to-agent mapping; the hub owns it |
| [#68559](https://github.com/NousResearch/hermes-agent/issues/68559) Multiplexed gateway ignores routed profile terminal backend | closed, fixed | per-profile backends inside one process leaked |
| [#72348](https://github.com/NousResearch/hermes-agent/issues/72348) Discord allow/deny gates process-global under multiplexing | closed, fixed | same class of leak; another reason for one process per agent |

These historical isolation and routing issues inform the failure cases we test.
The hub owns identity, access and scheduling; one pod isolates each agent
(ADR-0001). No tracker outcome changes the Engine or creates a dependency.

## 18. Memory layer

Decision record: [ADR-0020](adr/0020-memory-layer.md) (includes the store
comparison and the Unity Ontology verdict).

### 18.1 Levels and what lives where

| Level | Facts | Decisions | Skills | Documents |
|---|---|---|---|---|
| Personal (user and personal agent) | `USER.md`, `MEMORY.md`; long tail in bank `u:<user>` | user's own, in the personal bank with provenance | `skills/` in `KUMOREN_HOME` (agent-evolved), personal registry level | user uploads in the workspace |
| Team (team, project) | approved facts in bank `t:<team>`; team agent experience in `ta:<agent>` | approved decisions and conventions in `t:<team>` with a review date | team level of the registry, versioned, label pointers | team documents retained into `t:<team>` with source ACL tags |
| Organisation | learned snippets in `o:<domain>` from wikis, glossaries, repositories | governed pages (`DRAFT → PUBLISHED`) by domain stewards | platform level of the registry | source documents stay in their systems; snippets link back |

### 18.2 Carriers and the snapshot

| Carrier | Where | In the workspace snapshot? | Deleted by |
|---|---|---|---|
| `MEMORY.md`, `USER.md` | `KUMOREN_HOME` in the agent pod | yes, every turn end | snapshot chain purge |
| `state.db` (disposable SQLite cache) | private `KUMOREN_HOME` | no | discard on restart or revocation; authoritative history stays in the hub |
| `skills/` (non-executable data) | `KUMOREN_HOME`; shared skills fetched by digest at wake | personal ones yes, shared ones re-fetched | snapshot purge; registry for shared |
| Hindsight banks (facts, observations, mental models, pages, documents) | Hindsight database in the platform PostgreSQL | no | bank delete, document delete (cascades to derived memories), bulk delete by tag |
| Governed pages, proposals, provenance, feedback | hub tables (RLS) and a git repository | no | hub operation |

The Engine calls the hub memory API explicitly for merged recall, retention
and working-file edits. Context compaction is not deletion or automatic
promotion. Restoring a snapshot does not roll back Hindsight; the bank is
the long-term truth and files are the working copy.

### 18.3 Banks and authorization

Agent pods never reach Hindsight. The hub resolves banks from the turn token,
queries them in parallel, merges and cuts to budget. Hindsight runs with a
Kumoren `TenantExtension` (accepts only hub-signed requests) and an
`OperationValidatorExtension` (refuses a bank, tag filter or operation not in
the claims). Actions in the `Authorizer`: `memory.read`, `memory.retain`,
`memory.propose`, `memory.approve`, `memory.forget`, `memory.export`,
`memory.read_foreign` (break-glass, audited and notified). Hub memory tables
are under row-level security; Hindsight's own tables are upstream schema and are
isolated by the validator, a separate database role and, where wanted, a schema
per team.

| Bank | Read | Write |
|---|---|---|
| `u:<user>` | the user's personal agent, the user | the personal agent; the user edits and forgets |
| `ta:<team-agent>` | team agents and members' agents | the team agent |
| `t:<team>` | team members' agents, team agents | hub only, after steward approval |
| `o:<domain>` | everyone, filtered by source ACL tags per document | connectors |
| `o-pages` | everyone who sees the domain; drafts owner and stewards | hub, on publish |

### 18.4 Flows

```
personal agent ──memory.propose──► draft (provenance, taint, similar items)
                                      │ team steward: approve / edit / reject
                                      ▼ (14 days without answer → expired)
                                  retain into t:<team>
personal skill ──skill.propose──► review + evals ──► team label "default" moves
                                                      │ agents get the digest on next wake
                                                      ▼ rollback = move the label back
wiki / git / glossary ──connector sync──► o:<domain> snippets (fail-safe: no sync removes >75 %)
snippet or agent draft ──knowledge.create_draft──► steward publishes ──► o-pages
```

Nothing reaches team or organisation memory without a human decision.

### 18.5 Conflicts, staleness, budget

- Personal: Hindsight consolidation; a correction invalidates the old memory
  and retains the new one.
- Team and organisation: a contradicting proposal is shown next to the item it
  contradicts; supersession is a steward action (`valid_until`,
  `superseded_by`).
- TTL: gotchas and incidents 30 days unless pinned; decisions and conventions
  have a review date (180 days).
- Ranking: governed above learned, team above personal for team topics, then
  relevance.
- Budget per turn: 1,600 tokens of recall (personal 600, team 600,
  organisation 400) on top of `MEMORY.md`/`USER.md`; a relevance threshold, so
  "nothing relevant" costs 0 tokens; `reflect` only as an explicit tool.

### 18.6 Privacy and security

Prompt-injection isolation by taint (1.12); leaving a team removes the team's
banks from the next turn token; losing access to a source hides snippets
derived from it on the next recall (ACL tags checked on every call,
observations consolidated per tag set); right to be forgotten deletes the
personal bank, snapshots, conversation record and the documents whose
provenance names the person; export is one archive; every read of a bank the
principal does not own is recorded per turn; proposals get a PII check.

### 18.7 Operations

Backup with the platform PostgreSQL, verified by restore; Hindsight migrations
as a separate step; embedding model change = re-embed into a new bank version
behind an alias, then switch. For 1,000 users (400 daily active): about 1.6
million facts and 10–15 GB a year with 384-dimension local embeddings;
extraction and consolidation about 180 million tokens a month ($20–200 at
hypothetical prices, or a share of an in-house model). SLO: merged recall p95
≤ 300 ms; after 800 ms the turn goes on without recall.

## 19. Task workspace

Decision record: [ADR-0017](adr/0017-task-workspace.md). Boards per team or
person; a task has a creator, an assignee (user, personal agent or team agent)
and a human accountable owner; statuses `backlog, todo, in_progress, blocked,
in_review, done, cancelled`; each agent run is a `task_run` linked to a turn or
a compute job and can stop at `pending_approval` or `pending_job`; work done by
an agent reaches `done` only through a human review; triggers by schedule and
webhook. Sits between the control plane (identity, `Authorizer`, audit, queue)
and execution (agent pods, compute plane).

## 20. What the references contributed

[references.md](references.md) compares JupyterHub, Coder, GitLab, Backstage,
Databricks and Telegram Dictator, and about forty agent platforms, registries
and building blocks with their licences. In short
([ADR-0015](adr/0015-reference-platforms.md)): agent lifecycle from Coder and
JupyterHub; jobs from GitLab Runner; control/compute split, identity at the
installation level, service principals, compute policies, real-time usage and
one grant model for every asset from Databricks (both planes at the customer,
[mapping](references.md#12-databricks-architecture-patterns-only),
[ADR-0013](adr/0013-control-and-compute-planes.md)); owners on every catalog
record from Backstage; isolation and approval patterns from Dictator.

## Sources and confidence

The design was worked out in several Google AI Mode threads with a
devil's-advocate pass on each, then checked against package registries and
repositories on 20 December 2026. For current backend dependencies see the
[Gleam probe](spec/gleam-probe.md). Other references: Hindsight 1.3.3 (MIT);
agentgateway 1.8.1, Cedar,
kubernetes-sigs/agent-sandbox, Nacos and Unity Catalog are Apache-2.0. Each
reference platform was read by a separate reviewer against its own
documentation ([references.md](references.md)). Claims about project roadmaps,
renames and market adoption that could not be verified are not used as reasons
for decisions.