# Kumoren specification

Status: draft for review, 20 December 2026. Nothing is implemented yet.

This is the project specification. Every decision links to an ADR
(`docs/adr/`) or to a reference platform ([references.md](../references.md)).
The full design, numbers and failure analysis are in
[architecture.md](../architecture.md); this document is the short, binding
version.

Kumoren gives every employee of a company a personal AI agent with memory, and
teams shared agents, on the company's own infrastructure. Hub and Kumoren Engine use
Gleam on BEAM/OTP from v1. Hermes is a functional reference only.

[Agent Planner, Schedules, Kumoren Workspace and Team board](19-workspace.md)
answer different questions: one agent’s private queue, all authorized crons, parallel
project sessions and shared assignments respectively. Workspace opens through the Hub;
it is neither a filesystem nor a second scheduler. [Orca](https://orca.dev/) informs
session UX only; Multica informs the Team board only.

[ADR-0038](../adr/0038-module-contracts.md) governs both planes. Each bounded context
owns its data. Organize changes by scenario (vertical slices), call only public typed
Gleam contracts or versioned events, and keep SDKs behind local ports where dependencies
vary. Never import another context’s implementation or query its tables. MemoryPort
uses Hindsight first; model and compute adapters are replaceable under the same tests.
No shared business layer, cyclic imports, per-module database or microservice requirement.

Kumoren is **fully open source** (Apache-2.0): any company installs and runs it
itself, for free, without us ([ADR-0021](../adr/0021-fully-open-source.md)).
Target: about 1,000 users per installation on a Kubernetes cluster; the same
code on one machine for pilots.

---

## Chapters

The chapters below are the full specification; this page is the summary.
Screens are in [mockups/](mockups/) (HTML and PNG), diagrams in
[diagrams/](diagrams/). The provenance table (reference, mode and URL for
every component) is [chapter 3.2](03-components.md#32-full-provenance-table).

| Chapter |
|---|
| [1. Purpose, glossary and v1 boundaries](01-scope.md) |
| [2. Roles, user journeys, navigation, first result, failure, recovery, accessibility](02-roles-and-journeys.md) |
| [3. Components and technologies, provenance map, licences, versions](03-components.md) |
| [4. Planes and contracts](04-planes-and-contracts.md) |
| [5. Identity and security](05-identity-and-security.md) |
| [6. Kumoren Engine lifecycle](06-hermes-lifecycle.md) |
| [7. Team agents, delegation and tasks](07-team-agents-and-tasks.md) |
| [8. Memory and knowledge](08-memory-and-knowledge.md) |
| [9. Registry, skills and MCP](09-registry-skills-mcp.md) |
| [10. Models and compute](10-models-and-compute.md) |
| [11. Company infrastructure](11-company-infrastructure.md) |
| [12. Installation](12-installation.md) |
| [13. Operations and recovery](13-operations-and-recovery.md) |
| [14. Performance and quality](14-performance-and-quality.md) |
| [15. Pilot and rollout](15-pilot-and-rollout.md) |
| [16. Acceptance and release](16-acceptance-and-release.md) |
| [17. Web UI (`kumoren-ui`)](17-web-ui.md) |
| [18. Repositories and release boundaries](18-repositories.md) |
| [19. Workspace, Planner and Schedules](19-workspace.md) |

---

## 1. Technologies

| Area | Choice | Licence | Rejected (why) | Record |
|---|---|---|---|---|
| Hub language and framework | **Gleam** on BEAM/OTP, Wisp and Mist | Apache-2.0 | Phoenix application shell: would move domain behavior outside the typed core | [ADR-0018](../adr/0018-hub-and-ui-elixir-liveview.md) |
| Web UI | **`kumoren-ui`**: TypeScript, Vue 3.5, Nuxt 4 (SPA), Pinia, Nuxt UI 4; static assets on the hub origin | MIT, Apache-2.0 | Phoenix LiveView (UI part of ADR-0018, superseded); Lustre (small ecosystem); React/Next.js and Svelte/SvelteKit | [ADR-0036](../adr/0036-web-ui-vue-nuxt-pinia.md), [chapter 17](17-web-ui.md) |
| Agent runtime | **Kumoren Engine**, native Gleam | Apache-2.0 | second engine, fork and Python adapter: duplicate policy and lifecycle boundaries | [ADR-0014](../adr/0014-agent-runtime-hermes-python.md) |
| Database | **PostgreSQL** 16+ (customer's or bundled CloudNativePG) | PostgreSQL, Apache-2.0 | SQLite (two dialects), database per user, separate vector database | [ADR-0004](../adr/0004-state-in-postgres.md) |
| Queue and scheduler | **Oban** (open-source edition) on the same PostgreSQL | Apache-2.0 | own `SKIP LOCKED` queue; Temporal (a second stateful cluster); Redis/NATS | [ADR-0018](../adr/0018-hub-and-ui-elixir-liveview.md), [references §2](../references.md#2-agent-platforms-registries-and-building-blocks) |
| Object store | customer's **S3-compatible** store; bundled **SeaweedFS** for pilots; filesystem driver on one machine | Apache-2.0 | MinIO and Garage bundled (AGPL-3.0) | [ADR-0021](../adr/0021-fully-open-source.md) |
| Long-term memory | **MemoryPort**, initially Hindsight 1.3 behind the hub, local embeddings by default | MIT | Mem0 (runner-up), Graphiti/Zep (needs a graph database; Zep server is cloud), Letta (a competing runtime), own pgvector layer | [ADR-0020](../adr/0020-memory-layer.md) |
| Organisation knowledge | Unity Ontology model (pages, snippets, stewards) in hub tables + a Hindsight bank | Apache-2.0 (ours) | running Unity Catalog OSS (JVM, unreleased branch) | [ADR-0020](../adr/0020-memory-layer.md) |
| LLM gateway | **LiteLLM** core (MIT part only) + Kumoren quota and token hook | MIT | LiteLLM enterprise directory; own full gateway | [ADR-0007](../adr/0007-model-gateway.md) |
| MCP data plane | **agentgateway** + catalog, vault and approvals in the hub | Apache-2.0 | own MCP proxy; IBM ContextForge (overlaps) | [ADR-0006](../adr/0006-mcp-hub.md) |
| Registry | own tables in the hub, Nacos AI-registry model | Apache-2.0 (ours) | Nacos (second JVM cluster), Consul (BSL), etcd, CRDs | [ADR-0016](../adr/0016-registry-in-hub-postgres.md) |
| Authorization | `Authorizer` over PostgreSQL roles and delegations; **Cedar** as optional policy language | Apache-2.0 | OPA (does not embed in BEAM), OpenFGA/SpiceDB (extra service) | [ADR-0005](../adr/0005-access-layer-and-policy-engine.md) |
| Telemetry | OpenTelemetry SDKs, OTLP out | Apache-2.0 | bundling an LLM-observability product | [ADR-0009](../adr/0009-observability-and-evals.md) |
| Install | Helm umbrella chart; `docker compose` for one machine | Apache-2.0 | CRD operator in the core | [ADR-0011](../adr/0011-install-helm-without-operator.md), [ADR-0003](../adr/0003-two-deployment-modes.md) |

## 2. Layers, boundaries and contracts

Template: Coder and JupyterHub for the agent lifecycle, GitLab Runner for jobs,
Databricks for the control/compute split ([ADR-0015](../adr/0015-reference-platforms.md)).

| Layer | Owns | Does not own | Record |
|---|---|---|---|
| **Control plane (hub)** | identity, teams, `Authorizer`, sessions (one BEAM process per active agent), scheduler, registry, task workspace, quotas, usage, audit, rollout of runtime images | reasoning, tool execution, heavy compute | [ADR-0001](../adr/0001-control-plane-and-runtime-boundary.md), [ADR-0016](../adr/0016-registry-in-hub-postgres.md), [ADR-0017](../adr/0017-task-workspace.md) |
| **Agent runtime** | one sleeping pod per agent: Kumoren Engine, isolated snapshot, working files, light commands in a `terminal` container | credentials for tools, database access | [ADR-0001](../adr/0001-control-plane-and-runtime-boundary.md), [ADR-0008](../adr/0008-code-sandbox.md) |
| **Compute plane** | jobs and later interactive sessions on CPU/GPU pools, artifacts and logs in the object store | conversations, skills, memory | [ADR-0013](../adr/0013-control-and-compute-planes.md) |
| **Memory** | personal, project, team and organisation memory; working files in the snapshot; Hindsight banks; governed knowledge | authorization decisions (asks the hub) | [ADR-0020](../adr/0020-memory-layer.md) |
| **Tools / MCP** | MCP gateway, catalog, credential vault, tool profiles, approvals, output truncation | agent identity (gets it from the turn token) | [ADR-0006](../adr/0006-mcp-hub.md), [ADR-0019 §8](../adr/0019-review-items-and-v1-guards.md) |
| **Identity and access** | OIDC login, teams from IdP groups (SCIM after v1), delegation, turn tokens, break-glass | — | [ADR-0005](../adr/0005-access-layer-and-policy-engine.md) |
| **Observability** | JSON logs, audit stream, OTel traces and metrics, usage table, evals as release gates | an LLM-observability product | [ADR-0009](../adr/0009-observability-and-evals.md) |

Contracts (all versioned, additive within a major version; hub release R
serves consumers of releases R and R−1,
[chapter 4.10](04-planes-and-contracts.md#410-versioning-and-compatibility)):

- **Runtime API v1** (hub ↔ agent pod, pod dials out): `POST /v1/turns:next`
  (long poll; returns turn id, profile bundle digest, input or continuation,
  turn token), heartbeat every ~30 s, NDJSON events `token`,
  `tool_call.started|finished`, `checkpoint` (`pending_approval`,
  `pending_job`, `pending_call`), `approval.request`, `job.submitted`, `artifact`, `final`,
  `error`; turn end with the snapshot digest; cancel ([architecture §6](../architecture.md#6-hub--kumoren-engine-boundary), [ADR-0001](../adr/0001-control-plane-and-runtime-boundary.md)).
- **Bundle API** (registry → pod): `GET /v1/agents/{id}/bundle` with ETag;
  `bundle_changed` hint on the hub stream ([ADR-0016](../adr/0016-registry-in-hub-postgres.md)).
- **Turn token** (JWT, 1–5 min): subject agent, actor user, teams, tool
  scopes, model policy, memory banks; verified locally by gateways and the
  memory validator ([architecture §7.2](../architecture.md#72-what-the-agent-may-do-on-the-humans-behalf-delegation), [ADR-0005](../adr/0005-access-layer-and-policy-engine.md)).
- **Model gateway**: OpenAI-compatible HTTP with the turn token; usage events
  and the actual model to the hub ([ADR-0007](../adr/0007-model-gateway.md)).
- **MCP hub**: Streamable HTTP; `search → describe → call`; hub MCP servers
  `compute`, `knowledge`, `tasks`, `memory` ([ADR-0006](../adr/0006-mcp-hub.md)).
- **Job spec** `kumoren.dev/job/v1` and job events; `job.finished` wakes the
  agent ([ADR-0013](../adr/0013-control-and-compute-planes.md)).
- **MemoryPort**: typed Gleam contract; optional provider capabilities, Hub authorization and
  no implicit migration ([ADR-0020](../adr/0020-memory-layer.md)).
- **Events inside the hub**: local glubsub, PostgreSQL `LISTEN/NOTIFY` hints across replicas,
  replay from the journal ([chapter 4](04-planes-and-contracts.md));
  durable work only through Oban jobs.
- **Admin and automation API**: REST/JSON with OpenAPI; every UI action is an
  API call (Dictator's "the window is a view", [references §1.3](../references.md#13-telegram-dictator-wrapping-hermes-safely)).

## 3. Company infrastructure

| Dependency | Required? | Replaceable by | Notes | Record |
|---|---|---|---|---|
| Kubernetes (a supported upstream version, checked by preflight) | for cluster mode | `docker compose` on one host | namespace-scoped Role, no CRDs, no ClusterRole in the core; optional second namespace or cluster for compute | [ADR-0011](../adr/0011-install-helm-without-operator.md) |
| OIDC IdP | yes | any OIDC provider (Keycloak, Entra ID, Okta, ADFS); bundled Keycloak for pilots without an IdP | identity key `(issuer, subject)`; groups claim → teams | [ADR-0005](../adr/0005-access-layer-and-policy-engine.md) |
| SCIM | no (after v1) | login-time group sync with short sessions | SCIM endpoint in the hub for deprovisioning between logins, after v1 | [ADR-0005](../adr/0005-access-layer-and-policy-engine.md), [ADR-0021](../adr/0021-fully-open-source.md) |
| PostgreSQL 16+ with pgvector | yes | external HA cluster or bundled CloudNativePG | one database with schemas `hub` and `oban`; separate Hindsight database and role ([13.6.2](13-operations-and-recovery.md#1362-hub-and-oban-in-one-database)) | [ADR-0004](../adr/0004-state-in-postgres.md) |
| S3-compatible store | yes (cluster) | any S3 API; SeaweedFS bundled; filesystem on one host | snapshots, artifacts, logs, skill bundles | [ADR-0021](../adr/0021-fully-open-source.md) |
| Secrets | yes | Kubernetes Secrets or an external secret store; master key from KMS or a Secret | tool credentials only in the MCP hub vault | [architecture §11](../architecture.md#11-data-encryption-backup), [ADR-0006](../adr/0006-mcp-hub.md) |
| Network | yes | — | default-deny egress through the egress proxy by name; pods and runners dial out to the hub (no inbound ports), as Databricks secure cluster connectivity | [references §1.2](../references.md#12-databricks-architecture-patterns-only) |
| LLM endpoints | yes | any OpenAI-compatible endpoint: in-house vLLM/SGLang or a provider the customer chooses | probed availability; no default model and no silent fallback, the user picks an allowed model | [ADR-0007](../adr/0007-model-gateway.md), [ADR-0030](../adr/0030-model-endpoints-gateway-no-default.md) |
| Embedding model | yes (memory) | local model by default (e.g. `multilingual-e5-small`), or any OpenAI-compatible embeddings endpoint | no SaaS embeddings by default | [ADR-0020](../adr/0020-memory-layer.md) |
| Corporate CA | if present | — | added to every trust store, never replacing it | [architecture §4](../architecture.md#4-install-into-somebody-elses-cluster), [ADR-0011](../adr/0011-install-helm-without-operator.md) |
| GPU nodes | no | compute pool only if the customer has them | Kueue integration is after v1 ([chapter 1.6](01-scope.md#16-out-of-v1-review-5-cuts)) | [ADR-0013](../adr/0013-control-and-compute-planes.md) |

## 4. Rollout in a company

1. **Install.** Run the installer identity check before `helm upgrade --install`
   (or use `kumoren install` for both steps). The probe runs as a pre-install hook or
   alone with `kumoren preflight`. [Chapter 12](12-installation.md) limits preflight to
   prerequisites, external endpoints and supplied secrets. Bundled services, generated
   secrets and the storage class are probed after installation. Telemetry off,
   update checks off ([ADR-0011](../adr/0011-install-helm-without-operator.md), [ADR-0021](../adr/0021-fully-open-source.md)).
2. **Pilot on one team**: the owner’s ML team (about ten people) moves from its
   self-built hub to Mattermost and the web UI ([chapter 15](15-pilot-and-rollout.md)). A default skill set and
   tool profile, one team agent ([ADR-0015](../adr/0015-reference-platforms.md),
   [architecture §16](../architecture.md#16-open-questions)). Measured: wake-up p95,
   tokens per turn, recall precision, approvals per day, cost per user; these
   numbers replace the estimates in section 5 of the architecture.
3. **Onboarding users.** First OIDC login creates a working personal agent
   with the default skills and tools — no ticket, no empty catalog. Tool
   connections by OAuth in the UI. A user can export or delete everything
   ([ADR-0005](../adr/0005-access-layer-and-policy-engine.md), [ADR-0020](../adr/0020-memory-layer.md)).
4. **Onboarding teams.** A team is a record: members from an IdP group, team
   admins, team skills, a team agent as a service principal, team credentials
   in the vault, a budget. No new namespace, Service or secret path
   ([architecture §1.10](../architecture.md#110-personal-and-team-environments), [ADR-0003](../adr/0003-two-deployment-modes.md)).
5. **Upgrades.** One version = one set of images and one chart. Migrations as
   a separate retried step (expand → migrate → contract). Hub, gateways and UI
   roll with Helm; agent pods take the new runtime image on their next wake;
   an optional per-team pin is the canary. Eval gate before a new runtime
   image or model route ([ADR-0019 §7](../adr/0019-review-items-and-v1-guards.md), [architecture §12](../architecture.md#12-upgrades)).
6. **Quotas and cost.** Per team and per user: tokens and money (per calendar month
   by default, and a per-turn fuse), concurrent CPU/GPU for jobs, GPU-hours, storage. Hard stop
   at the model gateway, soft alerts for compute; required cost tags on jobs;
   real-time `usage` table and a chargeback report by team, agent and skill
   (Databricks compute policies and system tables, [references §1.2](../references.md#12-databricks-architecture-patterns-only)).

## 5. Build or adopt

| Program | Verdict | Reason | Record |
|---|---|---|---|
| Hermes Agent | **idea only** | historical comparison, not a dependency | [ADR-0014](../adr/0014-agent-runtime-hermes-python.md) |
| Hindsight | **first replaceable adapter** | MIT, PostgreSQL, local models | [ADR-0020](../adr/0020-memory-layer.md) |
| LiteLLM | **embed** (MIT core, our auth/quota hook) | provider formats are a maintenance trap | [ADR-0007](../adr/0007-model-gateway.md) |
| agentgateway | **adopt as is** | MCP protocol handling and per-tool policy | [ADR-0006](../adr/0006-mcp-hub.md) |
| Wisp, Mist, gleam_otp, Oban OSS and Ecto SQL via a thin Elixir bridge | **adopt** as libraries | mature, permissive licences | [ADR-0018](../adr/0018-hub-and-ui-elixir-liveview.md) |
| Cedar | **adopt** as optional policy engine (port process) | readable policies for security teams | [ADR-0005](../adr/0005-access-layer-and-policy-engine.md) |
| Multica | **own analogue** (task module) | licence conditions cannot be passed to Kumoren users; no OIDC; telemetry on | [ADR-0017](../adr/0017-task-workspace.md) |
| Nacos | **own analogue** (registry tables) | second JVM cluster and permission model | [ADR-0016](../adr/0016-registry-in-hub-postgres.md) |
| Backstage | **not needed**; integrate a customer's existing one as an MCP server | a framework to assemble, no runtime | [references §1.1](../references.md#11-mechanism--kumoren-what-we-take) |
| Unity Catalog OSS (Ontology) | **own analogue** of the model and MCP contract | unreleased JVM branch, table-based permissions | [ADR-0020](../adr/0020-memory-layer.md) |
| Temporal | **not needed** | Oban on PostgreSQL covers queue and schedules | [ADR-0018](../adr/0018-hub-and-ui-elixir-liveview.md) |
| Coder | **not needed** (ideas only) | AGPL plus paid governance; Terraform per start | [ADR-0015](../adr/0015-reference-platforms.md) |
| JupyterHub | **not needed** (ideas only) | single-process hub, static roles | [ADR-0015](../adr/0015-reference-platforms.md) |
| GitLab Runner | **own analogue** of the pull model | job spec and grants are ours | [ADR-0013](../adr/0013-control-and-compute-planes.md) |
| kubernetes-sigs/agent-sandbox | **optional backend** for the runtime driver where its CRDs are allowed | the core needs no CRDs | [references §2](../references.md#2-agent-platforms-registries-and-building-blocks) |
| Keycloak | **optional bundle** for pilots without an IdP | any OIDC IdP is the default | [ADR-0005](../adr/0005-access-layer-and-policy-engine.md) |
| CloudNativePG, SeaweedFS | **optional bundle** | for pilots; production uses the customer's PostgreSQL and S3 | [ADR-0021](../adr/0021-fully-open-source.md) |
| Mem0, Graphiti, Letta, Consul, etcd, Open WebUI, Dify, n8n, Conductor | **not needed** | reasons in the comparison tables | [references §2](../references.md#2-agent-platforms-registries-and-building-blocks) |

## 6. Decisions

[Chapter 1](01-scope.md) records the settled scope. The hub uses Gleam/OTP;
the three-day slice measures behaviour, not language suitability. The separate UI uses
Vue, Nuxt and Pinia. Deployment supplies model endpoints; there is no default model.

### Implementation decisions and evidence

[Four upstream checks and their release tests](upstream-boundaries.md) separate source
inspection from the isolated Hermes experiment.

1. **Stack.** [Gleam/OTP](gleam-probe.md) owns supervision; [Oban OSS](oban-probe.md) owns durable jobs.
   Measure the backend slice without reopening the stack (chapter 3).
2. **Runtime.** [Historical probes](hermes-probe.md) showed replay, not safe suspension.
   The native Engine checkpoints before effects; the gateway enforces model selection
   including helpers (chapters 6 and 10).
3. **Approval.** Only the gateway submits the approval for authorization and executes the
   bound operation. The continuation consumes a receipt, so it cannot spend approval twice (§4.12).
4. **Loss.** A lost attempt permits one safe recovery. Uncertain effects interrupt the turn
   until reconciled; a fresh model call ID cannot prove a new intent (§6.9).
5. **Jobs.** Exact-object transfers avoid prefix-wide authority. Protected reads pass through
   the hub so revocation still works after a link was issued (chapters 8, 10 and 11).
6. **Upgrade.** Health unblocks Helm; a digest-specific postflight admits users. Combining them
   would make the hook wait for itself (§12.7 and §13.3).
7. **Mattermost.** Split thread history by linked author as well as agent and thread: visibility
   of a reply does not confer another participant’s authority (chapter 7).
8. **Memory.** A recall budget does not require injecting team facts. Measure personal turns
   losing persistence and review the design at 20%, never relax source checks (§8.4).
9. **Accountability.** The team owns the agent. A named admin handles incidents without
   gaining data access by designation (chapters 5 and 7).
10. **Releases.** Independent component versions avoid empty releases. A signed distribution
    pins a tested set, so rollback remains reproducible (§18.8).
11. **Evidence.** Synthetic inputs qualify the candidate, not production scale. Pilot inputs
    precede expansion and GA (§16.6); the separate burst calculation in §14.4 preserves the
    30-second queue limit rather than claiming the default pool meets it.
