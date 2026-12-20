# Kumoren specification

Status: draft for review, 20 December 2026. Nothing is implemented yet.

This is the project specification. Every decision links to an ADR
(`docs/adr/`) or to a reference platform ([references.md](../references.md)).
The full design, numbers and failure analysis are in
[architecture.md](../architecture.md); this document is the short, binding
version.

Kumoren gives every employee of a company a personal AI agent with memory, and
teams shared agents, on the company's own infrastructure. The agent runtime is
upstream [Hermes Agent](https://github.com/NousResearch/hermes-agent) (MIT).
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
| [6. Hermes lifecycle](06-hermes-lifecycle.md) |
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

---

## 1. Technologies

| Area | Choice | Licence | Rejected (why) | Record |
|---|---|---|---|---|
| Hub language and framework | **Elixir** 1.20 on BEAM, OTP release; Phoenix 1.8 | Apache-2.0, MIT | Gleam (no Kubernetes/OIDC/OTel libraries, FFI everywhere); Go (no actor model); Python (thousands of long-lived sessions); Elixir shell + Gleam core (two languages, unmaintained `mix_gleam`) | [ADR-0018](../adr/0018-hub-and-ui-elixir-liveview.md), [references §3](../references.md#3-hub-and-ui-stack-candidates) |
| Web UI | **`kumoren-ui`**: TypeScript, Vue 3.5, Nuxt 4 (SPA), Pinia, Nuxt UI 4; static assets on the hub origin | MIT, Apache-2.0 | Phoenix LiveView (UI part of ADR-0018, superseded); Lustre (small ecosystem); React/Next.js and Svelte/SvelteKit | [ADR-0036](../adr/0036-web-ui-vue-nuxt-pinia.md), [chapter 17](17-web-ui.md) |
| Agent runtime | **Hermes Agent** (Python) unchanged, plus our thin `kumoren-runtime` | MIT | stateless Hermes pool (loses accumulated state); rewrite in Elixir now; hard fork | [ADR-0014](../adr/0014-agent-runtime-hermes-python.md), [ADR-0019 §9](../adr/0019-review-items-and-v1-guards.md) |
| Database | **PostgreSQL** 16+ (customer's or bundled CloudNativePG) | PostgreSQL, Apache-2.0 | SQLite (two dialects), database per user, separate vector database | [ADR-0004](../adr/0004-state-in-postgres.md) |
| Queue and scheduler | **Oban** (open-source edition) on the same PostgreSQL | Apache-2.0 | own `SKIP LOCKED` queue; Temporal (a second stateful cluster); Redis/NATS | [ADR-0018](../adr/0018-hub-and-ui-elixir-liveview.md), [references §2](../references.md#2-agent-platforms-registries-and-building-blocks) |
| Object store | customer's **S3-compatible** store; bundled **SeaweedFS** for pilots; filesystem driver on one machine | Apache-2.0 | MinIO and Garage bundled (AGPL-3.0) | [ADR-0021](../adr/0021-fully-open-source.md) |
| Long-term memory | **Hindsight** 1.3 behind the hub, local embeddings by default | MIT | Mem0 (runner-up), Graphiti/Zep (needs a graph database; Zep server is cloud), Letta (a competing runtime), own pgvector layer (fallback) | [ADR-0020](../adr/0020-memory-layer.md) |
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
| **Agent runtime** | one sleeping pod per agent: Hermes, `HERMES_HOME`, working files, light commands in a `terminal` container | credentials for tools, database access | [ADR-0001](../adr/0001-control-plane-and-runtime-boundary.md), [ADR-0008](../adr/0008-code-sandbox.md) |
| **Compute plane** | jobs and later interactive sessions on CPU/GPU pools, artifacts and logs in the object store | conversations, skills, memory | [ADR-0013](../adr/0013-control-and-compute-planes.md) |
| **Memory** | personal, team and organisation memory; Hermes files in the snapshot; Hindsight banks; governed knowledge | authorization decisions (asks the hub) | [ADR-0020](../adr/0020-memory-layer.md) |
| **Tools / MCP** | MCP gateway, catalog, credential vault, tool profiles, approvals, output truncation | agent identity (gets it from the turn token) | [ADR-0006](../adr/0006-mcp-hub.md), [ADR-0019 §8](../adr/0019-review-items-and-v1-guards.md) |
| **Identity and access** | OIDC login, teams from IdP groups, SCIM, delegation, turn tokens, break-glass | — | [ADR-0005](../adr/0005-access-layer-and-policy-engine.md) |
| **Observability** | JSON logs, audit stream, OTel traces and metrics, usage table, evals as release gates | an LLM-observability product | [ADR-0009](../adr/0009-observability-and-evals.md) |

Contracts (all versioned, additive within a major version; hub release R
serves consumers of releases R and R−1,
[chapter 4.10](04-planes-and-contracts.md#410-versioning-and-compatibility)):

- **Runtime API v1** (hub ↔ agent pod, pod dials out): `POST /v1/turns:next`
  (long poll; returns turn id, profile bundle digest, input or continuation,
  turn token), heartbeat every ~30 s, NDJSON events `token`,
  `tool_call.started|finished`, `checkpoint` (`pending_approval`,
  `pending_job`, `pending_call`), `approval.request`, `job.submitted`, `artifact`, `final`,
  `error`; turn end with the snapshot digest; cancel ([architecture §6](../architecture.md#6-hub--python-boundary), [ADR-0001](../adr/0001-control-plane-and-runtime-boundary.md)).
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
- **Memory API** (hub ↔ Hermes memory provider): `prefetch`, `retain`,
  `propose`, `forget`, mapped to Hermes' `MemoryProvider` hooks; the hub calls
  Hindsight with signed claims ([ADR-0020](../adr/0020-memory-layer.md)).
- **Events inside the hub**: PostgreSQL `LISTEN/NOTIFY` and Phoenix PubSub;
  durable work only through Oban jobs.
- **Admin and automation API**: REST/JSON with OpenAPI; every UI action is an
  API call (Dictator's "the window is a view", [references §1.3](../references.md#13-telegram-dictator-wrapping-hermes-safely)).

## 3. Company infrastructure

| Dependency | Required? | Replaceable by | Notes | Record |
|---|---|---|---|---|
| Kubernetes (a supported upstream version, checked by preflight) | for cluster mode | `docker compose` on one host | namespace-scoped Role, no CRDs, no ClusterRole in the core; optional second namespace or cluster for compute | [ADR-0011](../adr/0011-install-helm-without-operator.md) |
| OIDC IdP | yes | any OIDC provider (Keycloak, Entra ID, Okta, ADFS); bundled Keycloak for pilots without an IdP | identity key `(issuer, subject)`; groups claim → teams | [ADR-0005](../adr/0005-access-layer-and-policy-engine.md) |
| SCIM | no (after v1) | login-time group sync with short sessions | SCIM endpoint in the hub for deprovisioning between logins, after v1 | [ADR-0005](../adr/0005-access-layer-and-policy-engine.md), [ADR-0021](../adr/0021-fully-open-source.md) |
| PostgreSQL 16+ with pgvector | yes | external HA cluster or bundled CloudNativePG | hub, Oban, Hindsight in separate databases/roles | [ADR-0004](../adr/0004-state-in-postgres.md) |
| S3-compatible store | yes (cluster) | any S3 API; SeaweedFS bundled; filesystem on one host | snapshots, artifacts, logs, skill bundles | [ADR-0021](../adr/0021-fully-open-source.md) |
| Secrets | yes | Kubernetes Secrets or an external secret store; master key from KMS or a Secret | tool credentials only in the MCP hub vault | [architecture §11](../architecture.md#11-data-encryption-backup), [ADR-0006](../adr/0006-mcp-hub.md) |
| Network | yes | — | default-deny egress through the egress proxy by name; pods and runners dial out to the hub (no inbound ports), as Databricks secure cluster connectivity | [references §1.2](../references.md#12-databricks-architecture-patterns-only) |
| LLM endpoints | yes | any OpenAI-compatible endpoint: in-house vLLM/SGLang or a provider the customer chooses | probed availability; no default model and no silent fallback, the user picks an allowed model | [ADR-0007](../adr/0007-model-gateway.md), [ADR-0030](../adr/0030-model-endpoints-gateway-no-default.md) |
| Embedding model | yes (memory) | local model by default (e.g. `multilingual-e5-small`), or any OpenAI-compatible embeddings endpoint | no SaaS embeddings by default | [ADR-0020](../adr/0020-memory-layer.md) |
| Corporate CA | if present | — | added to every trust store, never replacing it | [architecture §4](../architecture.md#4-install-into-somebody-elses-cluster), [ADR-0011](../adr/0011-install-helm-without-operator.md) |
| GPU nodes | no | compute pool only if the customer has them | Kueue integration is after v1 ([chapter 1.6](01-scope.md#16-out-of-v1-review-5-cuts)) | [ADR-0013](../adr/0013-control-and-compute-planes.md) |

## 4. Rollout in a company

1. **Install.** One command: `helm upgrade --install` (or `docker compose up`
   on one host); preflight runs as a Helm pre-install hook and can also be run
   alone with `kumoren preflight`. Preflight checks what exists before the
   release: Kubernetes version, quota for the size preset, DNS and reachability
   of the IdP and model endpoints, the corporate CA, the database, the object
   store and every referenced secret. Postflight runs in the cluster after the
   release and proves the storage class and the runtime class with a probe PVC
   and a probe pod; the hub admits users only after it has passed
   ([chapter 12](12-installation.md), [ADR-0032](../adr/0032-install-checks-split-oidc-default.md)).
   Telemetry off, update checks off ([ADR-0011](../adr/0011-install-helm-without-operator.md), [ADR-0021](../adr/0021-fully-open-source.md)).
2. **Pilot on one team**: the owner's ML team, about 10 people, moving off its
   existing self-built agent hub ([chapter 1.4](01-scope.md#14-owner-decisions-of-20-december-2026),
   decision 2; [chapter 15](15-pilot-and-rollout.md)). One messenger (the
   company's Mattermost), the web UI, a default skill set and tool profile, one
   team agent ([ADR-0015](../adr/0015-reference-platforms.md)). Measured: wake-up p95,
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
| Hermes Agent | **adopt as is** | the agent and its accumulated state are the product; changes go upstream | [ADR-0014](../adr/0014-agent-runtime-hermes-python.md) |
| Hindsight | **embed** (behind the hub, with our tenant and validator extensions) | best fit with Hermes, MIT, PostgreSQL, documents with cascade delete, local models | [ADR-0020](../adr/0020-memory-layer.md) |
| LiteLLM | **embed** (MIT core, our auth/quota hook) | provider formats are a maintenance trap | [ADR-0007](../adr/0007-model-gateway.md) |
| agentgateway | **adopt as is** | MCP protocol handling and per-tool policy | [ADR-0006](../adr/0006-mcp-hub.md) |
| Oban, Ecto, Phoenix, `k8s`, `oidcc` | **adopt** as libraries | mature, permissive licences | [ADR-0018](../adr/0018-hub-and-ui-elixir-liveview.md) |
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
| Mem0, Graphiti, Letta, Consul, etcd, Open WebUI, Dify, n8n, Orca, Conductor | **not needed** | reasons in the comparison tables | [references §2](../references.md#2-agent-platforms-registries-and-building-blocks) |

## 6. Open questions

The eight questions that stood here are closed by the owner decisions of
20 December 2026 ([chapter 1.4](01-scope.md#14-owner-decisions-of-20-december-2026)):
pilot team and messenger (decision 2), IdP (3), one steward (4), backup
retention as a setting (5), SCIM after v1 (6), no default model (7), restricted
delegation in v1 (8), Vue UI (9).

Still open. Items 3–11 are places where chapters disagree; each needs one
decision and then one edit, and until then neither side is binding. Item 2
was checked against the upstream sources (section 6.1).

1. **Hub stack.** [ADR-0018](../adr/0018-hub-and-ui-elixir-liveview.md)
   (Gleam → Elixir) stays conditional until the owner confirms it after the
   three-day backend slice (decision 1,
   [chapter 3.7](03-components.md#37-conditional-stack-decision-adr-0018)).
2. **Hermes does not resume a paused tool call.** Chapters 4, 6 and 10 need
   upstream Hermes to pause inside a tool call, be restored in a new pod and
   continue from an injected result. The Hermes source does the opposite
   (section 6.1): on resume it removes an unanswered tool call or answers it
   with an "effect unknown" notice, and its approvals wait in process memory.
   The choice is between another mechanism (the tool returns "pending" at
   once and the result arrives as a new turn), a change accepted upstream, or
   a fork; [ADR-0014](../adr/0014-agent-runtime-hermes-python.md) has to
   record which, and the three chapters follow it.
3. **Who executes an approved call.** [Chapter 6.7](06-hermes-lifecycle.md#67-resume-api)
   says the MCP gateway runs the approved call and only its result returns to
   Hermes. [Chapter 4.12](04-planes-and-contracts.md#412-epoch-checked-mutations)
   and chapter 5 describe a caller that presents the approval to
   `mutations:authorize`. One of the two has to go.
4. **Turn after a lost pod.** Chapter 4 marks the turn `lost` and enqueues one
   recovery turn; [chapter 6.9](06-hermes-lifecycle.md#69-failure-modes) marks
   it `interrupted` and asks the user when an external action had started.
5. **Object-store access of jobs.** Chapter 10 mounts prefix-scoped
   object-store credentials into a job; chapter 11 gives pods pre-signed URLs
   only and calls a prefix-wide credential inadmissible.
6. **Upgrade gate.** Chapter 12 makes the hub Ready as soon as its schema is
   current, so that Helm can finish, and runs postflight afterwards; chapter 13
   says a new hub pod is not ready until postflight has passed for its digest.
7. **Shared Mattermost threads.** Chapter 7 maps one thread to one Hermes
   session whose principal is the author of each post, and also forbids mixing
   the history of two principals in one session.
8. **Protected context and Hermes memory.** A personal session that takes in
   team-tagged content loses Hermes memory and skill writes or becomes
   no-persist ([chapter 8.4.3](08-memory-and-knowledge.md#843-context-tag-set-and-protected-context)),
   while team recall is part of every turn's budget. How often that happens
   decides whether the reason for a pod per agent
   ([ADR-0019 §9](../adr/0019-review-items-and-v1-guards.md)) still holds; it
   needs a number from the pilot.
9. **Owner of a team agent.** Chapter 5 says team agents have no single owner;
   chapter 7 names an accountable team admin on each one.
10. **Release coupling.** Chapter 16.4.1 releases every repository under one
    version; chapter 18.8 lets components release on their own and pins them
    on a train. [ADR-0037](../adr/0037-repository-boundaries.md) is still
    proposed.
11. **Order of v1 acceptance.** Chapter 14 wants every test of 14.9 recorded
    on an HA stand before v1, `TP-SC-02` and `TP-SC-03` take their inputs from
    the pilot, and chapter 16 puts the pilot cutover (G3) after a release
    candidate with all automated tests green (G1). `TP-SC-05` also asks for a
    wake queue wait of p95 ≤ 30 s where chapter 14's own arithmetic gives up
    to 150 s for 300 wakes in one minute.

### 6.1 Checked against upstream sources, 20 December 2026

A read of the source at the commits named; nothing was run. "Holds" means
the interface exists as the specification assumes. Versions and licences of
Hermes (`v1.0.7`), Hindsight (1.3.3), agentgateway (`v1.8.1`) and of the Hex
and npm packages in chapters 3 and 17 match the registries.

| Component | Holds | Does not hold, or needs work |
|---|---|---|
| Hermes Agent, `main` at `1a58f091` | `MemoryProvider` with `prefetch`, `sync_turn` and `on_pre_compress`, registered by entry point; terminal environment providers that also carry the file tools; `pre_tool_call` and `post_tool_call` hooks that can block or modify a call; interrupt of a running turn | No resume of a pending tool call after a restart: `agent/replay_cleanup.py` removes a dangling `assistant(tool_calls)` tail or answers it "effect is UNKNOWN", and approvals block on in-memory queues (`approval/gate.py`, default timeout 300 s). MCP headers are fixed at connect, so a turn token per turn needs a reconnect or a local proxy. Auxiliary calls fall through to other providers when their keys are present (`agent/auxiliary_client.py`), so `auxiliary.*` has to be pinned. `updates.check` and plugin `auto_apply` are on by default (`hermes_cli/config_defaults.py`), against principle 2 of chapter 1. |
| LiteLLM, `main` at `c5c31c52` (1.116.0) | `custom_auth` and the `CustomLogger` pre-call, post-call and response-header hooks are in the MIT part with no licence check | Built-in JWT auth is enterprise only, so the turn token is verified in our own `custom_auth`. `litellm[proxy]` depends on `litellm-enterprise`, so the image has to be built without it. The proxy refuses to start without a master key. `LITELLM_OFFLINE_MODE=true` is needed to stop its default fetches. There is no queue for streaming requests on 429 and no "waiting" notice to the client, which chapter 10 asks for. |
| agentgateway, `main` at `e561e52`; hooks also present in `v1.8.1` | JWT with JWKS; per-tool CEL rules; `extAuthz` and the gRPC `ExtMcp` guardrail receive tool name and arguments and can change them; standalone mode from a config file without CRDs | No revocation feed (`jti` is ignored), no `search → describe → call` surface, no truncation of results with an artifact store. These are hub code or a separate MCP server, and the hub has to serve the `ExtMcp` or `extAuthz` protocol. |
| Hindsight, `main` at `8fab6ba` (1.3.3) | PostgreSQL with pgvector only; local embeddings and reranker; tenant and operation-validator extensions loaded by environment variable; tags with strict matching; cascade delete by document | Retain, consolidation and reflect need an LLM endpoint, and no chapter budgets its cost. `validate_consolidate` is defined but never called, so background consolidation is not checked against claims. The stock Hermes integration calls Hindsight from the agent process with a bank chosen by the client, so Kumoren needs its own provider through the hub. Authentication is off by default. |

Not checked: the upstream issue numbers in architecture §17 and any behaviour
at run time.
