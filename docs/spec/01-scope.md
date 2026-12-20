# 1. Purpose, glossary and v1 boundaries

See [§19.1](19-workspace.md#191-product-boundaries-and-provenance) for the four product surfaces.

[ADR-0038](../adr/0038-module-contracts.md) defines module ownership, vertical slices and adapter boundaries.

Purpose. This chapter states what Kumoren is, for whom, and where version 1
stops. It fixes the vocabulary that every other chapter uses, lists the owner
decisions of 20 December 2026 as binding requirements, and names every
capability that is deliberately out of v1 together with the reason, so that no
later chapter can quietly re-introduce it as mandatory. A statement in another
chapter that contradicts the boundaries in sections 1.5–1.7 is a defect of
that chapter, not an extension of scope.

## 1.1 What Kumoren is

Kumoren is a fully open-source (Apache-2.0) platform that gives every employee
of a company a personal AI agent with memory, and gives teams shared agents, on
the company's own infrastructure. The hub and the sole agent implementation,
Kumoren Engine, are separate Gleam/BEAM OTP releases from v1. The hub owns identity, sessions,
memory governance, tools, models, compute, audit and installation.

- **Target installation:** one company of about 1,000 employees on its own
  Kubernetes cluster; the same code base on one machine for trials and small
  pilots ([ADR-0003](../adr/0003-two-deployment-modes.md)).
- **Who runs it:** the company itself, for free, without the authors and
  without any vendor service ([ADR-0021](../adr/0021-fully-open-source.md)).
  Every dependency must pass the test "can an outside company install and run
  it itself, for free, without the vendor and without us?"
- **Shape:** a control plane (the hub) separate from the agent runtime (one
  sleeping pod per agent) and from the compute plane (jobs)
  ([ADR-0001](../adr/0001-control-plane-and-runtime-boundary.md),
  [ADR-0013](../adr/0013-control-and-compute-planes.md)). The full component
  map with provenance is in [chapter 3](03-components.md#32-full-provenance-table).

### 1.1.1 Three scenarios v1 must serve

| Scenario | Who | What "works" means in v1 |
|---|---|---|
| Employee | any member signed in through the company IdP | first sign-in creates a working personal agent; after choosing an allowed model the employee gets a first answer in the web UI or Mattermost; the agent remembers across days; risky actions ask for approval; the employee can export or delete everything they own |
| Team | a team of members with a team admin and one steward | a team agent with team credentials and a budget; members call it from the web UI or a Mattermost thread; knowledge becomes shared only after the steward approves a proposal; tasks for people and agents on one board |
| Operator | the platform admin of the installing company | one-command install with external checks before and in-cluster checks after; upgrade and rollback; backup and an isolated restore drill; quotas and cost by person, team and model; an audit trail a security auditor can search |

### 1.1.2 Building blocks named in this chapter

Provenance per [ADR-0035](../adr/0035-provenance-modes.md); the full table is
in [chapter 3](03-components.md#32-full-provenance-table).

- Hermes Agent (historical functional reference only) — idea — https://github.com/NousResearch/hermes-agent
- Kumoren Engine (`kumoren-runtime`), hub modules, `Authorizer`, executors — own, no reference
- Hindsight — adopt — https://github.com/vectorize-io/hindsight
- LiteLLM (MIT core, isolated transport) — adopt — https://github.com/BerriAI/litellm
- agentgateway — adopt — https://github.com/agentgateway/agentgateway
- Keycloak (option) — adopt — https://github.com/keycloak/keycloak
- Vue — adopt — https://github.com/vuejs/core
- Nuxt — adopt — https://github.com/nuxt/nuxt
- Pinia — adopt — https://github.com/vuejs/pinia
- Nuxt UI — adopt — https://github.com/nuxt/ui
- Oban — adopt — https://github.com/oban-bg/oban
- Mattermost API — adopt — https://developers.mattermost.com/api-documentation/
- Workspace session UX — idea — https://github.com/stablyai/orca
- Agent Planner, Schedules and Kumoren Workspace — own — [chapter 19](19-workspace.md)
- Multica — idea — https://github.com/multica-ai/multica
- Unity Catalog ontology — idea — https://github.com/unitycatalog/unitycatalog/tree/ontology
- Nacos AI resource model — idea — https://github.com/alibaba/nacos/blob/develop/specs/en/ai/ai-resource-model-spec.md
- ClickHouse (later) — adopt — https://github.com/ClickHouse/ClickHouse

### 1.1.3 Pilot

The pilot is the owner's ML team, about 10 people, replacing the team's
existing self-built agent hub; the pilot messenger is the company's Mattermost
([chapter 15](15-pilot-and-rollout.md)).

## 1.2 Principles (binding)

1. **Fully open source.** Everything in the repository is Apache-2.0 under
   DCO. No enterprise edition, no licence key, no feature reserved for a paid
   tier ([ADR-0021](../adr/0021-fully-open-source.md)).
2. **No mandatory closed or cloud service.** Every dependency has a
   self-hosted default and is replaceable. No telemetry to anyone by default;
   update checks off.
3. **One engine.** Kumoren Engine runs in a pod per agent. The model chooses
   strategy and working context; the platform keeps full results separately under
   ACLs, immutable audit, budgets, approvals and durable checkpoints. There is no
   external engine adapter, third-party hook or plugin loader, fork or self-update
   ([ADR-0014](../adr/0014-agent-runtime-hermes-python.md)).
4. **The hub decides, gateways enforce.** All access decisions are made by the
   `Authorizer` in the hub; the model gateway, the MCP gateway and the memory
   validator enforce claims and mandatory live Hub decisions, never claims alone.
5. **Release execution slots while paused.** A durable wait uses a checkpoint;
   inline completion without one never queues a continuation (§10.14). Outstanding
   liabilities remain reserved.
6. **Revocation reaches background work.** A person who loses access stops
   causing actions, including scheduled and continued ones
   ([chapter 5](05-identity-and-security.md)).
7. **Explicit over silent.** No default model, no silent model fallback, no
   automatic promotion of memory, no hidden widening of rights in delegation.
8. **Every borrowed part is declared.** Each component carries a provenance
   mode, a URL and a licence ([ADR-0035](../adr/0035-provenance-modes.md)).

## 1.3 Glossary

Terms are used exactly as defined here. A chapter that needs a new term adds
it to this table through the integrator, not locally.

| Term | Definition |
|---|---|
| hub | The Gleam/BEAM control plane (Wisp/Mist HTTP and SSE, `gleam_otp`, PostgreSQL, Oban OSS). It owns identity, teams, sessions, scheduling, registry, task workspace, quotas, usage, audit and runtime rollout. One active replica plus a standby in v1; `kumoren-ui` is a separate Vue 3/Nuxt/Pinia SPA. |
| agent pod | The Kubernetes pod (or host container set in single-node mode) of one agent. Created by the hub on wake, stopped on sleep. |
| `agent` container | The container in the agent pod that runs Kumoren Engine, holds the private `KUMOREN_HOME=/home/agent/.kumoren` and the turn token. |
| `terminal` container | The container in the agent pod that runs permitted light shell commands for personal agents; team shell is disabled. It has no turn token, sees only the shared data volume and cannot write engine configuration or skills ([chapter 6](06-hermes-lifecycle.md)). |
| `kumoren-runtime` | Repository for Kumoren Engine, its Runtime API client, gateway clients, terminal backend, memory and `compute` tools. `config.yaml` is trusted and read-only; skills are data, never executable; `state.db` is a disposable local SQLite cache, not recovery state. |
| compute plane | Where jobs run, separate from the agent pods. |
| executor | A module of the hub release that runs jobs: `kubernetes` (cluster mode) or `local` (rootless Podman on one machine). Not a separate runner process in v1. |
| job | A unit of heavy work described by the spec `kumoren.dev/job/v1`, queued in Oban and run by an executor. |
| turn | One unit of agent work: input in, model and tool steps, events out, ending with `final`, `error` or a checkpoint. |
| turn token | A JWT with lifetime and live renewal per [§5.4.4](05-identity-and-security.md#544-authority-lifetimes), minted by the hub per turn (and per delegation hop), carrying agent subject, user actor, teams, tool scopes, model policy, memory banks and the hub epoch. |
| checkpoint | The durable pause point of a turn: `pending_approval` (waiting for a human), `pending_job` (waiting for a job), `pending_call` (waiting for a delegated agent call). |
| wake / sleep | Starting an agent pod and restoring its snapshot / stopping it after idle time. |
| snapshot | The saved state of a workspace as two archives under one manifest with a generation number: `home` (= eligible `KUMOREN_HOME` data, excluding cache and trusted config, saved at every turn end) and `work` (the rest of the workspace, saved on sleep and on explicit save). |
| restore view | Only the hub accesses S3. Before pod delivery it verifies the original and signs a filtered view bound to the source manifest digest, generation, exclusions and output digests. Recheck current ACLs on delivery; unknown denies. Never send the original. |
| bank | A Hindsight memory bank. Prefixes: `u:` personal; `ta:` team-agent private working state, never readable by other users' agents; `t:` team governed, written only by the hub after steward approval; `o:` organisation learned; `o-pages` organisation governed. |
| steward | The one person who approves proposals into a team's `t:` bank or publishes organisation pages for a domain. |
| proposal | A draft of shared memory with provenance, waiting for a steward. |
| approval card | The single representation of an approval request, identical in the web UI and in Mattermost: initiator, target, arguments, changes, deadline, scope. |
| offline grant | An explicit, revocable permission for an agent to act for a user while the user is not present (schedules, continuations). |
| background start check | The IdP status-and-groups query through the `IdpStatus` adapter before every background start, retry and continuation. |
| delegation chain | A synchronous agent-to-agent call path identified by `chain_id`, `parent_call_id` and `call_id`; depth at most 2 edges from the root (depth 0). |
| epoch | The leadership generation of the hub; checked before every mutation so a former leader cannot commit. |
| operation key | The idempotency key of an external action; retries reuse it. |
| `Authorizer` | The hub interface `check(principal, action, resource, context)` behind every access decision. |
| model endpoint | An OpenAI-compatible endpoint registered by the operator. |
| model gateway | Gleam policy proxy before LiteLLM MIT core; mandatory in the company profile. |
| MCP gateway | agentgateway, the data plane for MCP traffic. |
| vault | The only home of tool credentials, inside the MCP hub. |
| registry | Hub tables of skills, MCP servers, tool profiles, agent profiles, model policies and knowledge domains with immutable versions and labels. |
| task workspace (board) | The hub module where people and agents share tasks, runs and reviews. |
| preflight / postflight | External checks before install (IdP, DNS, endpoints, CA, S3, DB, quotas) / in-cluster checks after install (bundled services, probe PVC, probe pod with RuntimeClass). |
| quota reservation / settlement | One root reservation with call and job sublimits, including model and compute. Unknown costs remain covered until evidence arrives ([§10.7](10-models-and-compute.md#107-reservation-and-settlement)). |

## 1.4 Owner decisions of 20 December 2026

These are requirements, not open questions. The former open-questions list in
the old spec index is closed by them.

| # | Decision | Where it is specified |
|---|---|---|
| 1 | Gleam/BEAM OTP for hub and Engine catches type errors before agent-written code runs. Use Wisp/Mist, `gleam_otp`, Oban OSS via thin Elixir FFI and Ecto SQL/Postgrex ([ADR-0018](../adr/0018-hub-and-ui-elixir-liveview.md)). The three-day slice measures backend memory, event throughput and session recovery. | [chapter 3](03-components.md#37-backend-measurements-adr-0018) |
| 2 | Pilot = the owner's ML team (~10 people), replacing its existing self-built agent hub; messenger = the company's Mattermost. | [chapter 15](15-pilot-and-rollout.md) |
| 3 | IdP: the company's OIDC IdP by default; bundled Keycloak is an option. | [chapter 12](12-installation.md) |
| 4 | Team memory in v1: **one reviewer** per version (steward or §8.6.1 substitute) approves; no second approver. | [chapter 8](08-memory-and-knowledge.md) |
| 5 | Backup retention is a setting (`backup.retention`), not a promise of a number of days. | [chapter 13](13-operations-and-recovery.md) |
| 6 | SCIM after v1. In v1: short sessions **and** a status-and-groups check with the IdP before every background start, retry and continuation. | [chapter 5](05-identity-and-security.md) |
| 7 | The model is a setting: the operator registers any OpenAI-compatible endpoint; the user explicitly picks an allowed model and can switch on request. **No default model. No silent fallback.** | [chapter 10](10-models-and-compute.md) |
| 8 | Agent-to-agent delegation is in v1, restricted: synchronous call to a team or service agent only; rights = current user ∩ already-narrowed parent ∩ target (data rows, tools, memory, audience of the answer); depth ≤ 2 edges; audit of the whole chain; quota charged to the original caller. | [chapter 7](07-team-agents-and-tasks.md) |
| 9 | Web UI on Vue.js, Nuxt and Pinia: the separate SPA `kumoren-ui` (TypeScript, Nuxt UI) over the hub API `/api/v1` and SSE ([ADR-0036](../adr/0036-web-ui-vue-nuxt-pinia.md)). | [chapter 17](17-web-ui.md) |

## 1.5 In v1

Every v1 release must pass **standard**. **offline** is an additional delivery
profile only when explicitly claimed: supply the complete disconnected bundle
and pass IS-04 then, not as a condition of standard. Both deny egress by default;
standard may use explicitly approved destinations, not implicit Internet access.
An offline grant authorizes unattended work, not network access or a delivery
profile. See the [release matrix (§16.3)](16-acceptance-and-release.md).

| Area | v1 content | Chapter |
|---|---|---|
| Hub | one active replica plus standby, leadership on a dedicated direct connection, epoch-checked mutations, session actor per active agent, Oban queues and schedules in the hub database | [4](04-planes-and-contracts.md) |
| Identity | company OIDC by default, optional bundled Keycloak, teams from IdP groups, short web sessions, `IdpStatus` background start check, offline grants, break-glass | [5](05-identity-and-security.md) |
| Approvals | one approval card in web and Mattermost; `once` by default (fresh approval for every retry after consumption, even before send), `session` bounded, `always` as a separately managed grant | [5](05-identity-and-security.md) |
| Agent runtime | Kumoren Engine in a pod per agent, `agent` and `terminal` containers with a file boundary, scale to zero, two-archive snapshots, runtime image global plus per-team pin | [6](06-hermes-lifecycle.md) |
| Agent Planner, Schedules and Kumoren Workspace | private per-agent cards, shared schedule service with explicit targets, project-linked sessions and selected handoffs; neither the Team board nor the filesystem | [19](19-workspace.md) |
| Team agents and tasks | team and service agents, synchronous delegation within the limits of decision 8, shared board (§7; assigning a private agent shares only authorized task data and explicit returns, never its Planner or a delegation token) with fixed statuses, human acceptance of agent results, Mattermost threads; team shell disabled | [7](07-team-agents-and-tasks.md) |
| Memory | Engine working memory in `home`, Hindsight banks `u:`, `ta:`, `t:`, `o:`, `o-pages`, one steward, provenance and ACL intersection on derived data, export and deletion | [8](08-memory-and-knowledge.md) |
| Registry and tools | skills, MCP servers and profiles with immutable versions and labels; agentgateway with vault, catalog, `search → describe → call`, bounded excerpts with protected full results; static IdP client or PAT for external MCP clients | [9](09-registry-skills-mcp.md) |
| Models and compute | mandatory model gateway, no default model, reservation and settlement, per-turn fuse, 429 shaping; job spec, `kubernetes` and `local` executors, artifacts in S3 | [10](10-models-and-compute.md) |
| Install and operations | Helm umbrella chart and `docker compose`, preflight and postflight, upgrade with expand/migrate/contract, backup with configurable retention, isolated restore drill | [12](12-installation.md), [13](13-operations-and-recovery.md) |
| Observability | JSON logs, audit table and stream, OpenTelemetry traces and metrics, usage table, eval gates for skills and runtime upgrades | [14](14-performance-and-quality.md) |

## 1.6 Out of v1 (review §5 cuts)

The independent review of 20 December 2026 asked to remove the following from
the main v1 scenario. Each item is **out of v1**; chapters may mention it only
as "later" with a pointer to this table. The column "kept seam" names what v1
does so that the item can be added without a redesign.

| Item | Status | Reason | Kept seam |
|---|---|---|---|
| Network (pull) runner protocol for executors in other networks and GPU hosts | out of v1 | executors are modules of the hub release; a registration, lease and event protocol plus its security review is a large surface with no pilot need ([ADR-0019](../adr/0019-review-items-and-v1-guards.md)) | job spec `kumoren.dev/job/v1` and job events are already runner-neutral |
| Second agent loop or external runtime adapter | excluded | a single implementation owns reasoning and continuation ([ADR-0014](../adr/0014-agent-runtime-hermes-python.md)) | Runtime API v1 separates deployments, not engine choices |
| Team hierarchy (nested teams, inherited rights) | out of v1 | inherited access that cannot be lowered is a known failure of group trees; flat teams cover the pilot | teams are flat rows; a parent column can be added later |
| Interactive GPU sessions | out of v1 | needs session brokering, idle detection on GPUs and a separate cost model; jobs cover the pilot's heavy work | compute plane executor interface |
| Rich board customisation (custom statuses, workflows, fields, squads) | out of v1 | the minimal board with fixed statuses is enough to prove people and agents on one board ([ADR-0017](../adr/0017-task-workspace.md)) | `task.category` and `task_event` are generic |
| Snapshot deduplication and lazy restore | out of v1, and out of v1 sizing | wake-up measurements must show the need first; capacity and price must not assume savings from it (review B08, B11) | manifest with digests per archive |
| SCIM provisioning | out of v1 | owner decision 6; replaced in v1 by short sessions plus the background start check | `IdpStatus` adapter and `(iss, sub)` identity key |
| Cedar policy language | out of v1 | own RBAC and delegation tables behind the `Authorizer` cover ~30 teams; a second policy engine doubles the test matrix | `Authorizer` interface |
| Dynamic client registration (OAuth AS in the hub) | out of v1 | a static client registered once in the company IdP, or hub-issued personal access tokens, is enough; DCR adds an authorization server to secure ([ADR-0019](../adr/0019-review-items-and-v1-guards.md)) | agentgateway validates JWTs from any issuer |
| Bundled analytics cluster (ClickHouse, bundled collector, dashboards) | out of v1 | a second stateful system to back up; OTLP to the customer's backend plus usage and audit tables is enough | plain OTLP export |
| Running Nacos, Multica or Unity Catalog for the pilot | not run, in v1 or later | each is a second stateful service with its own identity; Multica's licence conditions cannot be passed on; only their ideas are taken ([chapter 3](03-components.md#32-full-provenance-table)) | registry, board and knowledge pages are hub modules |
| A second IdP for the pilot | not run | the company OIDC IdP is the default; Keycloak is bundled only where no IdP exists | any OIDC issuer |

Further items already deferred by the architecture stay out of v1 and must not
reappear as mandatory: multi-region and database per team; several active hub
replicas with per-agent leases; warm pod pools; envelope encryption per user;
RFC 8693 token exchange; parity across several messengers (v1 has the web UI
and Mattermost); semantic tool discovery; DLP routing and chargeback invoices;
citation metrics and gap queue for knowledge; RDF/OWL export; connectors beyond
Markdown and git; `slurm` and `ssh` executors; Kueue integration; gVisor or
Kata as a default (they stay optional via `runtimeClassName`); the all-in-one
image; automatic promotion of memory; a second
approver for team memory; asynchronous or background delegation; personal
agents as delegation targets; a stateless worker pool for chat
([ADR-0019 §9](../adr/0019-review-items-and-v1-guards.md)).

**Not cut for speed.** The review is explicit that the following must not be
removed to launch faster, and v1 must not ship without them: the background
start check and revocation of offline grants; restore and the restore drill;
negative tests (denied reads of foreign banks, denied third delegation hop,
denied cycles, approval invalidated by changed arguments, revoked user's
schedule cancelled).

## 1.7 What Kumoren does not do

- It is not a hosted service. There is no vendor control plane; both planes run
  at the customer.
- It does not host models. It routes to OpenAI-compatible endpoints the
  operator registers; serving models is the customer's choice.
- It is not a general workflow engine. Schedules and jobs exist to run agents
  and their heavy work, not arbitrary DAGs.
- It is not an IDE or a notebook server. The agent has a workspace and a
  terminal; interactive development environments are out of scope.
- It does not replace the company tracker, wiki or chat. It integrates with
  them (Mattermost, MCP servers of trackers, git for knowledge pages).
- It does not make prompt injection impossible. It contains it: taint marks,
  approvals for external writes in tainted turns, no automatic promotion.
- It cannot revoke what a person has already read. Revocation stops future
  reads and actions only ([chapter 8](08-memory-and-knowledge.md)).

## 1.8 Status of earlier records

- The v1 backend is Gleam ([ADR-0002](../adr/0002-language-gleam-on-beam.md)), not the earlier Elixir application design. See
  [ADR-0018](../adr/0018-hub-and-ui-elixir-liveview.md), the [Gleam probe](gleam-probe.md)
  for dependency versions and the [Oban probe](oban-probe.md) for transaction tests.
  Parameterized SQL and `Oban.insert` share one same-process `Repo.transaction`
  in one database (`hub`, `oban`); Hindsight has a separate database. Bound retries
  and fence domain writes independently of queue delivery. ADR-0010 is historical.
- The UI part of ADR-0018 (Phoenix LiveView) is superseded by
  [ADR-0036](../adr/0036-web-ui-vue-nuxt-pinia.md) (decision 9); LiveView is
  history, not a fallback.
- ADR-0012 (open core) is superseded by
  [ADR-0021](../adr/0021-fully-open-source.md). Text in ADR-0004–0007 and
  ADR-0013–0014 that mentions an enterprise edition, Gleam or an installable
  runner is historical; their amendment notes are binding.
- Rejected-platform comparisons live in [references.md](../references.md);
  chapters link there instead of repeating them.

## 1.9 How to read this specification

| Chapter | Question it answers |
|---|---|
| [2](02-roles-and-journeys.md) | Who uses Kumoren and how a first result, a failure and a recovery look |
| [3](03-components.md) | What each component is, where it comes from, under which licence |
| [4](04-planes-and-contracts.md) | Trust zones, runtime API, events, errors, leadership |
| [5](05-identity-and-security.md) | Threats, grants, revocation, approvals, secrets |
| [6](06-hermes-lifecycle.md) | Start, sleep, terminal boundary, snapshots |
| [7](07-team-agents-and-tasks.md) | Team agents, delegation, board |
| [8](08-memory-and-knowledge.md) | Banks, stewardship, ACL, deletion |
| [9](09-registry-skills-mcp.md) | Registry, skills, MCP authorization |
| [10](10-models-and-compute.md) | Model endpoints, quotas, jobs |
| [11](11-company-infrastructure.md) | Ports, CA, IdP, S3, DB, egress |
| [12](12-installation.md) | Install, preflight, postflight |
| [13](13-operations-and-recovery.md) | Upgrade, backup, restore, runbooks |
| [14](14-performance-and-quality.md) | Sizing, SLO, evals |
| [15](15-pilot-and-rollout.md) | Pilot cutover and waves |
| [16](16-acceptance-and-release.md) | Release criteria |
| [17](17-web-ui.md) | Web UI, API and browser security |
| [18](18-repositories.md) | Repository boundaries, contracts and release train |
| [19](19-workspace.md) | Agent Planner, Schedules, projects, handoffs and experiment history |

Language: "must" and "must not" are binding; "should" marks a default that an
operator may change with a recorded reason; "may" is optional.

## 1.10 Acceptance

1. Every term in section 1.3 is used with the same meaning in chapters 2–19;
   a search for the bank prefixes, checkpoint names and archive names finds no
   other definition.
2. No chapter lists an item of section 1.6 as required for v1; each mention
   carries "later" or "out of v1".
3. Each owner decision in section 1.4 has a requirement and an acceptance test
   in the chapter named in its row.
4. The specification contains no default model, no automatic memory promotion
   and one reviewer per version, not two approvers for team memory.
5. The negative tests listed under "not cut for speed" appear in
   [chapter 16](16-acceptance-and-release.md) as release criteria.
6. The specification names no vendor service as mandatory; every dependency in
   [chapter 3](03-components.md) has a self-hosted default.

## 1.11 Decision records

Used: [ADR-0001](../adr/0001-control-plane-and-runtime-boundary.md),
[ADR-0003](../adr/0003-two-deployment-modes.md),
[ADR-0013](../adr/0013-control-and-compute-planes.md),
[ADR-0014](../adr/0014-agent-runtime-hermes-python.md),
[ADR-0017](../adr/0017-task-workspace.md),
[ADR-0018](../adr/0018-hub-and-ui-elixir-liveview.md) (accepted),
[ADR-0019](../adr/0019-review-items-and-v1-guards.md),
[ADR-0021](../adr/0021-fully-open-source.md),
[ADR-0036](../adr/0036-web-ui-vue-nuxt-pinia.md),
[ADR-0035](../adr/0035-provenance-modes.md). Created: none.
