# Reference platforms and similar systems

Input to the [specification](spec/README.md), not a result in itself. The original platform survey was checked on
20 December 2026 against current documentation and GitHub (releases, licence
files), not from memory. Each platform was read by a separate reviewer; the
sources are linked in each row. Decision records: [ADR-0015](adr/0015-reference-platforms.md).

Selection rule for everything here, from the project owner: **can an outside
company install and run it itself, for free, without the vendor and without
us?** If not, the candidate is dropped or becomes an optional integration.

## 1. Mature self-hosted platforms

Why these six: four are the closest self-hosted patterns for "a place per user
on a shared cluster with a control plane" (JupyterHub, Coder), "groups, roles
and pull runners" (GitLab), "catalog with owners" (Backstage); Databricks is the
closest example of a control plane over the customer's own compute; Dictator is
the closest example of Hermes wrapped safely, at the scale of one user.
Grafana, Mattermost and Keycloak were considered and left out: their models
(org/team/folder, team/channel, realm) add nothing the six do not show, and
Keycloak is used as an IdP option, not as a template.

| Platform | Licence | Units | Access model (paid-only marked) | Per-user runtime | Extensibility | Install | Observability | Scale 1,000+ | Stack |
|---|---|---|---|---|---|---|---|---|---|
| [JupyterHub](https://github.com/jupyterhub/jupyterhub) 6.3.0 + [z2jh](https://z2jh.jupyter.org/en/stable/administrator/architecture.html) chart 4.5.0 | BSD-3-Clause, no paid tier | user → named servers; flat groups; services (bots with tokens) | [RBAC by scopes](https://jupyterhub.readthedocs.io/en/stable/rbac/index.html) with `!user`/`!group` filters, roles in static config; OIDC via authenticators; groups synced at login; no SCIM, no audit log | pod per user server ([KubeSpawner](https://github.com/jupyterhub/kubespawner)), PVC per user, [idle-culler](https://github.com/jupyterhub/jupyterhub-idle-culler) (default 1 h), placeholder pods, image pre-puller ([optimization](https://z2jh.jupyter.org/en/stable/administrator/optimization.html)) | Authenticator/Spawner/Proxy classes, `profileList` presets | `helm upgrade --install`; TLJH for one VM | Prometheus [`/metrics`](https://jupyterhub.readthedocs.io/en/stable/reference/monitoring.html); no OTel | no official numbers; "size for concurrent users" ([capacity planning](https://jupyterhub.readthedocs.io/en/stable/explanation/capacity-planning.html)); single hub replica, no HA | Python, SQLAlchemy, Node proxy |
| [Coder](https://github.com/coder/coder) v2.39.7 | AGPL-3.0 core + source-available `enterprise/` | user → group (Premium) → organization (Premium) → template → workspace | Owner/User Admin/Template Admin/Auditor/Member; OIDC free; **Premium:** groups, [IdP sync](https://coder.com/docs/admin/users/idp-sync), SCIM, [audit log](https://coder.com/docs/admin/security/audit-logs), organizations | workspace per user from a template; autostart/autostop free; dormancy, prebuilt pools, failure cleanup Premium ([schedule](https://coder.com/docs/templates/managing-templates/schedule)) | Terraform templates and modules; Coder Agents with skills and MCP | one Go binary, Docker, [Helm](https://coder.com/docs/install/server/kubernetes); external provisioners Premium | Prometheus, OTLP traces; **telemetry on by default**, sends the first user's email ([telemetry](https://coder.com/docs/admin/setup/telemetry)) | [validated architecture](https://coder.com/docs/install/plan/sizing) 1,200 workspaces: 3 coderd, 120 provisioners, Postgres 16 vCPU | Go, PostgreSQL, Terraform, WireGuard tailnet, React |
| [GitLab](https://gitlab.com/gitlab-org/gitlab) CE + Runner | MIT outside `ee/` (open core); Runner MIT | instance → group → subgroup (≤ 20, docs advise ≤ 5) → project | fixed role ladder, inheritance only upward ([permissions](https://docs.gitlab.com/user/permissions/)); OIDC/SAML free; **Premium/Ultimate:** group sync, [SCIM](https://docs.gitlab.com/administration/settings/scim_setup/), [audit events](https://docs.gitlab.com/user/compliance/audit_events/), custom roles | none per user; runners (instance/group/project) pull jobs by tags ([runners](https://docs.gitlab.com/ci/runners/runners_scope/)); `CI_JOB_TOKEN` valid only while a job runs ([job token](https://docs.gitlab.com/ci/jobs/ci_job_token/)) | CI templates and components, webhooks, custom executor | Linux package, Helm, Operator | Prometheus bundled; **Service Ping on by default** ([usage statistics](https://docs.gitlab.com/administration/settings/usage_statistics/)) | [1,000 users](https://docs.gitlab.com/administration/reference_architectures/1k_users/): one 8 vCPU / 16 GB node, 20 RPS | Ruby, Go, PostgreSQL, Redis |
| [Backstage](https://github.com/backstage/backstage) v1.58.0 | Apache-2.0; RBAC UI only in commercial Spotify Portal and Roadie | Domain → System → Component/API/Resource; Group/User; owner on every entity ([system model](https://backstage.io/docs/features/software-catalog/system-model)); `AiResource` kind and `mcp-server` API type in 2026 | [permission framework](https://backstage.io/docs/permissions/overview) `authorize(principal, permission, resource)`, policies in TypeScript; OIDC; org pulled from LDAP/Entra; [auditor](https://backstage.io/docs/backend-system/core-services/auditor) service | none (portal) | plugins, [scaffolder](https://backstage.io/docs/features/software-templates/), [actions registry → MCP](https://backstage.io/docs/ai/mcp-actions) | you generate and build your own app, then Helm | OpenTelemetry; no telemetry to Spotify | replicas behind a balancer ([scaling](https://backstage.io/docs/deployment/scaling)) | TypeScript, React, PostgreSQL |
| [Databricks](https://docs.databricks.com/aws/en/getting-started/high-level-architecture) (SaaS) | proprietary; [Unity Catalog OSS](https://github.com/unitycatalog/unitycatalog) Apache-2.0 | account → workspaces; Unity Catalog metastore per region shared by workspaces; `catalog.schema.object` | identity, [SCIM](https://docs.databricks.com/aws/en/admin/users-groups/scim/) and SSO at account level, users and groups assigned to workspaces; [service principals](https://docs.databricks.com/aws/en/admin/users-groups/service-principals) for automation; Unity Catalog grants on every securable | compute plane: classic (in the customer's cloud account) or serverless (in Databricks' account) | Unity Catalog securables incl. [skills over MCP](https://docs.databricks.com/aws/en/agents/uc-skills/) (beta) | vendor-operated control plane | [audit logs](https://docs.databricks.com/aws/en/admin/account-settings/audit-logs), [system tables](https://docs.databricks.com/aws/en/admin/system-tables/) incl. billing, [lineage](https://docs.databricks.com/aws/en/data-governance/unity-catalog/data-lineage) | up to 10,000 (new accounts 50,000) users and service principals per account ([identities](https://docs.databricks.com/aws/en/admin/users-groups/)) | JVM/Spark, cloud services |
| [Telegram Dictator](https://github.com/TelegramMessenger/Dictator) (created 2026-12-01) | MIT | one user, one Mac | policies on the Mac; agent cannot change them; `deny < confirm < allow` | Hermes in an isolated Linux VM, model key added outside the VM | plugins as one `.md` file with front matter and a setup block; agent writes plugins | macOS app | journal of every request | single user, desktop only | Swift, Hermes, Hindsight (local) |

### 1.1 Mechanism → Kumoren: what we take

**JupyterHub**

| Mechanism | Kumoren analogue | Verdict |
|---|---|---|
| server per user (KubeSpawner) behind a spawner interface | agent pod per agent; runtime driver `kubernetes` / `local` (ADR-0001, ADR-0003) | take |
| idle-culler | scale-to-zero with snapshot; activity includes schedules and jobs, not only HTTP | adapt |
| PVC per user | workspace snapshot in the object store | adapt (no 1,000 idle volumes) |
| scopes with `!user`/`!group` filters, tokens inherit owner minus downscoping | `Authorizer` + turn token scopes (ADR-0005) | adapt (roles in the database, not config) |
| groups from IdP claims at login | teams from OIDC claims | take |
| services (bots with own tokens) | hub-registered MCP servers, system agents | take |
| `profileList` | agent templates | take |
| placeholder pods, image pre-puller | warm capacity for wake-ups | not in v1 (measure first) |
| single hub process that owns the database | — | do not copy: hub is stateless over PostgreSQL with a standby |

**Coder**

| Mechanism | Kumoren analogue | Verdict |
|---|---|---|
| workspace from a versioned template | agent pod from an agent template | take |
| template versions, "workspace outdated" | runtime image and profile versions chosen by the hub | adapt (pod spec, no Terraform) |
| autostart/autostop, dormancy, quiet hours | sleep after idle, wake on message/schedule/job, archive dormant agents | take |
| provisioner job queue | hub queue (Oban) and compute executors | adapt |
| roles + template ACLs + Auditor role | `Authorizer` roles incl. security auditor (section 7.4) | adapt |
| groups, IdP sync, SCIM, audit (paid in Coder) | in Kumoren (Apache-2.0) | take, free |
| prebuilt pools | warm pool | not in v1 |
| Coder Agents (agent loop inside coderd, 5 concurrent agents without a paid licence, metering to the vendor) | — | reject as a component |

**GitLab**

| Mechanism | Kumoren analogue | Verdict |
|---|---|---|
| runners pull jobs by tags; instance/group/project scope | compute executors by labels (gpu, k8s, local) at platform/team scope (ADR-0013) | take |
| Kubernetes executor, pod per job | `kubernetes` executor | take |
| `CI_JOB_TOKEN` living only while the job runs | job grants minted at admission, revoked at the end | take |
| project/group access tokens (bot users) | service principals for team agents | take |
| group tree with inheritance that cannot be lowered | flat teams, explicit grants | do not copy |
| audit, SCIM, custom roles in paid tiers | in Kumoren (Apache-2.0) | take, free |

**Backstage**

| Mechanism | Kumoren analogue | Verdict |
|---|---|---|
| entity envelope with `owner`, `lifecycle`, relations | registry records for skills, MCP servers, agent profiles, knowledge domains | adapt (shape, not code) |
| `catalog-info.yaml` in git | skills and knowledge pages as code (ADR-0020) | adapt |
| actions registry exposed as MCP | hub's own MCP servers (`compute`, `knowledge`, `tasks`) | adapt |
| customer's existing Backstage | an optional MCP server in the catalog | take as integration |
| framework you assemble and build yourself | — | do not copy: Kumoren ships images and a chart |
| policies only in code, UI only in paid editions | data-driven roles with a UI in Kumoren (Apache-2.0) | do not copy |

### 1.2 Databricks: architecture patterns only

Databricks sells consumption (DBU) and runs the control plane and serverless
compute in its own account. Kumoren takes the patterns, not the business model:
both the control plane and the compute plane run at the customer, in one
cluster or in several.

| Databricks mechanism | Kumoren analogue | Verdict |
|---|---|---|
| control plane (UI, API, metadata, scheduler) separate from compute plane ([architecture](https://docs.databricks.com/aws/en/getting-started/high-level-architecture)) | hub vs compute plane (ADR-0013) | take, both at the customer |
| classic compute in the customer's account vs serverless in the vendor's | `kubernetes` executor in the customer's cluster(s); no vendor-hosted compute | adapt |
| account → workspace → metastore; one metastore per region shared by workspaces | installation → team environment → one memory and knowledge layer shared by all teams (ADR-0020) | adapt: account = installation, workspace ≈ team, metastore ≈ memory/knowledge + registry |
| identity, SCIM and SSO at account level; users and groups assigned to workspaces | identity in the hub per installation; teams get members (section 7) | take |
| service principals; "run as" a service principal so jobs survive people leaving | team agent as a service principal; jobs run as `job:<id>` on behalf of a principal | take |
| [compute policies](https://docs.databricks.com/aws/en/admin/clusters/policies): limits, max per user, max cost per hour, required tags | job admission policies: resource classes, per-team limits, required cost tags | take |
| [budgets](https://docs.databricks.com/aws/en/admin/account-settings/budgets): alerts; blocking only for AI gateway usage | soft alerts for compute; hard stop for model tokens at the gateway | take |
| [usage tags](https://docs.databricks.com/aws/en/admin/account-settings/usage-detail-tags), `system.billing.usage` (records within ~12 h) | `usage` table written by the hub in real time, team/agent/skill tags, chargeback report | adapt (real time, quotas need it) |
| [secure cluster connectivity](https://docs.databricks.com/aws/en/security/network/classic/): compute dials out to the control plane over 443, no inbound ports | agent pods and runners long-poll the hub; no inbound port on pods; runners in other networks pull | take |
| Unity Catalog: one grant model for data, models, functions, skills and now context | one `Authorizer` for agents, tools, skills, memory banks, knowledge | take |
| audit logs, lineage, system tables | `audit_events`, usage and job tables, readable as SQL views with RLS | adapt (lineage of artifacts later) |
| serverless vs classic | sleeping pod (fast restore) vs always-on pod; same trade-off | take the framing |
| DBU billing, vendor-hosted control plane | — | not taken |

### 1.3 Telegram Dictator: wrapping Hermes safely

| Dictator mechanism ([architecture](https://github.com/TelegramMessenger/Dictator/blob/main/docs/architecture.md), [CONTRIBUTING](https://github.com/TelegramMessenger/Dictator/blob/main/CONTRIBUTING.md), [usage](https://github.com/TelegramMessenger/Dictator/blob/main/docs/usage.md)) | Kumoren analogue | Verdict |
|---|---|---|
| the real model key never enters the VM; a proxy outside adds it, restricts endpoints and models, caps tokens | model gateway with turn tokens; no provider keys in pods (ADR-0007) | already in design |
| every tool goes through `ProxyServer /harness/<service>/<tool>` and `ToolRouter` (lockdown, injection guard) | MCP hub with policy per call (ADR-0006) and taint rules (ADR-0019) | take |
| `ToolCatalog` is the single source; the VM's MCP config and `harness_mcp.py` are generated from it | hub registry is the single source; the agent pod's MCP config is generated at wake (ADR-0016) | take |
| `deny < confirm < allow`: loosening security or raising spend asks; tightening never asks; the agent never reads secrets or approves itself | same rule for agent-initiated changes of its own settings and grants | take |
| `approval.request` event in the turn stream, answered by `POST /v1/runs/<run>/approval` (`once`/`session`/`always`/`deny`); an unanswered card is a denial | checkpoint `pending_approval`, answer from UI or messenger; timeout = deny | adapt: `once` is consumed on authorization; retries need fresh approval or reauthorization under live `session` or separately managed grants |
| `restartWhenIdle`: no restart in the middle of work; restart requests coalesce | runtime and config changes apply at the next wake or when the pod is idle | take |
| plugin = one `.md` with front matter and a setup block (`kind: vm` / `mcp`); the agent writes and exports plugins | data-only skill bundle without executable setup; agent-written skills are proposed through review (ADR-0020) | adapt |
| `ask_agent`, `delegate_to_agent` with depth limits; taint inherited along the chain | agent-to-agent calls through the hub with the caller's identity and taint | in v1, restricted: synchronous calls to team and service agents, depth ≤ 2 ([ADR-0023](adr/0023-synchronous-delegation-v1.md)); taint is inherited along the chain |
| missions (long jobs with people and follow-ups) | tasks with schedules (ADR-0017) | adapt later |
| "the window is just a view": every UI action is also a tool | every UI action is a hub API call, and agent tools use the same API | take |
| Hermes' own memory replaced by a shared memory service; Hindsight with local embeddings | Engine working memory; Hindsight as the long-term store (ADR-0020) | adapt |
| tool learning (lessons from failed calls) | — | not in v1 |

## 2. Agent platforms, registries and building blocks

Licence column first, because it decides most rows.

| Project | Version | Licence | Use directly / take idea / reject |
|---|---|---|---|
| [Hermes Agent](https://github.com/NousResearch/hermes-agent) | v1.0.7 | MIT | historical functional reference only; no dependency (ADR-0014) |
| [agentgateway](https://github.com/agentgateway/agentgateway) | v1.8.1 | Apache-2.0 | **use** as the MCP data plane (ADR-0006) |
| [LiteLLM](https://github.com/BerriAI/litellm) | — | MIT outside `enterprise/` | **use** core only; its telemetry is consent-gated and pinned off in our chart (ADR-0007) |
| [Hindsight](https://github.com/vectorize-io/hindsight) | v1.3.3 | MIT | **use** as long-term memory (ADR-0020) |
| [kubernetes-sigs/agent-sandbox](https://github.com/kubernetes-sigs/agent-sandbox) | v1.0.15 | Apache-2.0 | take idea; optional backend for the runtime driver where the cluster admin installs its CRDs (core needs no CRDs, ADR-0011) |
| [Nacos](https://github.com/alibaba/nacos) | 3.3.1 | Apache-2.0 | take the AI registry model; do not run it (ADR-0016) |
| [Consul](https://github.com/hashicorp/consul) | v2.1.1 | **BSL 1.1** | reject (licence) |
| [etcd](https://github.com/etcd-io/etcd) | v3.7.5 | Apache-2.0 | reject (a primitive; PostgreSQL covers it) |
| [MCP Registry](https://github.com/modelcontextprotocol/registry) | v1.8.41 | Apache-2.0 / MIT during relicensing | take `server.json` as import/export format |
| [agentregistry](https://github.com/agentregistry-dev/agentregistry) | v0.5.0 | Apache-2.0 | watch; pre-1.0, second catalog |
| [IBM ContextForge](https://github.com/IBM/mcp-context-forge) | v1.1.3 | Apache-2.0 | reject (overlaps agentgateway); "virtual servers" idea = our tool profiles |
| [Multica](https://github.com/multica-ai/multica) | v0.17.0 | **Apache-2.0 + extra conditions** (no hosting for third parties, no embedding in distributed products, branding kept) | take ideas only; cannot be bundled (ADR-0017) |
| [Orca](https://github.com/stablyai/orca) | v1.4.315 | MIT | [primary session UX reference](https://orca.dev/) for [Workspace](spec/19-workspace.md); rejected only for the Team board |
| [Plane](https://github.com/makeplane/plane) | — | AGPL-3.0 | optional external tracker via its MCP server, not bundled |
| [OpenHands](https://github.com/OpenHands/OpenHands) | v1.57.0 | MIT | take idea (sandboxed coding runs); could be a job image |
| [Open WebUI](https://github.com/open-webui/open-webui) | v0.14.3 | custom licence with branding clause | reject as bundled UI |
| [Dify](https://github.com/langgenius/dify) | 1.21 | modified Apache-2.0 (no multi-tenant service without permission) | reject |
| [n8n](https://github.com/n8n-io/n8n) | 3.6.8 | Sustainable Use License (fair-code) | reject as component; customers may connect it over MCP |
| [LobeHub](https://github.com/lobehub/lobehub) | v2.3.10 | LobeHub Community License | reject |
| [Flowise](https://github.com/FlowiseAI/Flowise) | 3.1.4 | Apache-2.0 + commercial `enterprise/` | reject (repository archived, open core) |
| [LibreChat](https://github.com/LibreChat-AI/LibreChat) | — | MIT | take UI ideas (projects, artifacts) |
| [kagent](https://github.com/kagent-dev/kagent) | v1.1.0 | Apache-2.0 | take idea (agents as Kubernetes resources); needs CRDs |
| [Agno](https://github.com/agno-agi/agno) | v3.3.5 | Apache-2.0 | take idea (runtime API separate from management UI) |
| [CrewAI](https://github.com/crewAIInc/crewAI) | 1.15.54 | MIT | reject (framework, not a platform) |
| [Microsoft Agent Framework](https://github.com/microsoft/agent-framework) | python-1.29.0 | MIT | reject (framework) |
| [Conductor](https://github.com/conductor-oss/conductor) | v3.34.12 | Apache-2.0 | reject (JVM workflow engine; the agent decides the next step) |
| [Temporal](https://github.com/temporalio/temporal) | — | MIT | reject for v1: a second stateful cluster; Oban on PostgreSQL covers our queue (ADR-0018) |
| [Unity Catalog OSS](https://github.com/unitycatalog/unitycatalog) `ontology` branch | unreleased | Apache-2.0 | take the model and MCP contract, not the JVM service (ADR-0020) |
| Mem0, Graphiti, Letta | see ADR-0020 | Apache-2.0 | reject or runner-up (ADR-0020) |
| Coder | v2.39.7 | AGPL-3.0 + source-available enterprise | reject as component (ADR-0015) |
| [SeaweedFS](https://github.com/seaweedfs/seaweedfs) | — | Apache-2.0 | bundled S3 server for pilots (MinIO and Garage are AGPL-3.0) |
| [CloudNativePG](https://github.com/cloudnative-pg/cloudnative-pg) | — | Apache-2.0 | bundled PostgreSQL operator, optional |
| [Kueue](https://github.com/kubernetes-sigs/kueue) | — | Apache-2.0 | use if the cluster already runs it |
| [pgvector](https://github.com/pgvector/pgvector) | — | PostgreSQL licence | use (via Hindsight) |
| [Cedar](https://github.com/cedar-policy/cedar) | — | Apache-2.0 | optional policy language behind `Authorizer` |

Interpretation of "Мультика" and "Орка" from the voice note: Multica
(multica-ai/multica) and Orca (stablyai/orca); both fit the context (team
workspace for agents; fleet of coding bots).

### 2.1 Idea credits for release review

Match these keys to [§3.2](spec/03-components.md#32-full-provenance-table).
This is a credit list, not a dependency list or a new upstream licence audit.
“Docs” credits published descriptions only. No reference grants us code, UI,
media, prompts, templates or operating permissions by implication.

[Agent Planner, Schedules and Kumoren Workspace](spec/19-workspace.md) are our
implementations (H38, H37, H40 and U20). Orca informs project session navigation
on screen 24, not scheduling, private admission on 22 or the shared Team board
(H39, screens 09–10). Multica informs assignment, not authorization or delegation
safety. Neither product supplies executable components or screen assets.

| Key | Idea source | Licence or reference terms | Scope |
|---|---|---|---|
| H22 | [JupyterHub spawner and idle culler 6.3.0](https://github.com/jupyterhub/jupyterhub) | BSD-3-Clause | lifecycle state machine and culler in the hub; no JupyterHub code |
| H23 | [Coder v2.39.7](https://github.com/coder/coder) | AGPL-3.0 (idea only, no code) | per-team runtime pin and autostop settings; no Coder code or assets |
| H24 | [Databricks high-level architecture](https://docs.databricks.com/aws/en/getting-started/high-level-architecture) | Docs | the two-plane boundary of [ADR-0013](adr/0013-control-and-compute-planes.md) |
| H27 | [Nacos AI resource model 3.3.1](https://github.com/alibaba/nacos/blob/develop/specs/en/ai/ai-resource-model-spec.md) | Apache-2.0 | immutable versions, labels, ETag, digest pinning, profile resolution ([ADR-0016](adr/0016-registry-in-hub-postgres.md)) |
| H28 | [Multica v0.17.0 — agents as assignees](https://github.com/multica-ai/multica) | Multica License (Apache-2.0 + additional conditions; idea only) | tasks, runs, reviews, acceptance by a human ([ADR-0017](adr/0017-task-workspace.md)) |
| H29 | [Multica v0.17.0](https://multica.ai/docs/agents) | Docs | mediated interaction only; H41 owns B02, U19 credits the call limit idea |
| H31 | [Databricks system tables](https://docs.databricks.com/aws/en/admin/system-tables/) | Docs | usage rows by person, team, model and request ID; not the reservation algorithm |
| H34 | [GitLab Runner](https://docs.gitlab.com/runner/) | Docs | nothing in v1; the job spec stays runner-neutral |
| U18 | [LibreChat](https://github.com/LibreChat-AI/LibreChat) | MIT | layout and interaction ideas; no LibreChat code |
| U19 | [Dictator architecture](https://github.com/TelegramMessenger/Dictator/blob/main/docs/architecture.md) | MIT | approval prompts, mediated calls, limits and idle-only restarts; no code |
| R01 | [Hermes Agent (historical source `1a58f091`)](https://github.com/NousResearch/hermes-agent) | MIT | historical functional reference only; no dependency ([ADR-0014](adr/0014-agent-runtime-hermes-python.md)) |
| R02 | [FreeHand](https://github.com/microsoft/FreeHand/blob/deb58939a78916349ffe50c50deeae555c7e770f/src/freehand/runtime/agent.py#L1869-L2000) | MIT (no code shipped) | model-directed context and action selection, not an extension API |
| K05 | [Databricks Unity Ontology](https://docs.databricks.com/aws/en/unity-ontology/) | 2026-12-20 consulted edition; rights unverified; no redistribution | typed objects, actions and dependencies |
| K06 | [Andrej Karpathy LLM Wiki](https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f) | 2026-12-20 consulted edition; rights unverified; no redistribution | incremental linked drafts and citation lint |
| K07 | [Garry Tan GBrain](https://github.com/garrytan/gbrain) | 2026-12-20 consulted edition; rights unverified; no redistribution | hybrid retrieval and temporal evidence |
| K01 | [Unity Catalog ontology branch, pinned commit `b71d00c6`](https://github.com/unitycatalog/unitycatalog/tree/ontology) | Apache-2.0 | hub tables for domains, pages, snippets; no JVM service is run |
| U21 | [Orca v1.4.315](https://github.com/stablyai/orca) | MIT | [parallel sessions](https://orca.dev/), switching, inspecting changes and steering only; not Team board, code or assets |
| A01 | [IETF draft](https://datatracker.ietf.org/doc/draft-ietf-httpapi-idempotency-key-header/) | IETF Trust (draft) | request identity, not an external guarantee |
| A02 | [RFC 7662](https://www.rfc-editor.org/rfc/rfc7662) | IETF Trust (specification) | active principal check |
| A03 | [RFC 7644](https://www.rfc-editor.org/rfc/rfc7644) | IETF Trust (specification) | SCIM, not implemented in v1 |
| A04 | [Claude Code](https://docs.anthropic.com/en/docs/claude-code/iam) | Docs | permission modes, not decision semantics |
| A05 | [Cloak](https://github.com/danielberkompas/cloak) | MIT | envelope pattern only |
| A06 | [MCP Registry v1.8.41](https://github.com/modelcontextprotocol/registry) | Apache-2.0 / MIT during relicensing | server.json shape only |
| A07 | [Databricks compute policies](https://docs.databricks.com/aws/en/admin/clusters/policies) | Docs | required cost tags |
| A08 | [SLSA v1.0](https://slsa.dev/spec/v1.0/provenance) | Community Specification License 1.0 | build provenance fields |
| A09 | [REUSE](https://reuse.software/spec/) | CC-BY-SA-4.0 (docs) | headers and licence files |
| A10 | [GitLab Omnibus](https://gitlab.com/gitlab-org/omnibus-gitlab) | MIT (core only) | separate packaging cadence |
| A11 | [GitLab charts](https://gitlab.com/gitlab-org/charts/gitlab) | MIT (core only) | separate chart versions |
| A12 | [GitLab](https://docs.gitlab.com/charts/installation/version_mappings/) | Docs | distribution to component version map |
| A13 | [Backstage community plugins](https://github.com/backstage/community-plugins) | Apache-2.0 | compatibility declarations |
| A14 | [Kubernetes staging](https://github.com/kubernetes/kubernetes/tree/master/staging) | Apache-2.0 | single contract source |
| A15 | [Kubernetes](https://kubernetes.io/releases/version-skew-policy/) | Docs | explicit compatibility window |
| A16 | [Grafana](https://github.com/grafana/grafana) | AGPL-3.0 (idea only) | when to merge back |
| A17 | [argo-helm](https://github.com/argoproj/argo-helm) | Apache-2.0 | independent chart releases |
| A18 | [Author’s notes 192](https://t.me/robofuture/192) | No reuse grant assumed | specialist versus project; no text copied |
| A19 | [Workflow demonstration](https://youtu.be/Cr7MtQMvYZY) | No reuse grant assumed | steering several sessions |
| A20 | [Author’s notes 184](https://t.me/robofuture/184) | No reuse grant assumed | learning from reviewed outcomes |
| A21 | [Crew template](https://github.com/Rai220/crew_template) | No reuse grant assumed | role separation, no templates copied |
| A22 | [Vertical slices](https://www.jimmybogard.com/vertical-slice-architecture/) | Docs | group a change around one use case |
| A23 | [Hexagonal architecture](https://alistair.cockburn.us/hexagonal-architecture/) | Docs | replace dependencies through ports |

## 3. Hub and UI stack candidates

The v1 backend and sole Kumoren Engine use Gleam on BEAM OTP. Static checking
catches type and exhaustiveness errors before agent-generated code runs. The UI
remains Vue 3, Nuxt and Pinia ([ADR-0036](adr/0036-web-ui-vue-nuxt-pinia.md)).
The three-day backend slice measures memory, throughput and recovery; it does not
reopen the stack decision. For versions see the [Gleam probe](spec/gleam-probe.md);
for transaction and delivery tests see the [Oban probe](spec/oban-probe.md).

| Adopted dependency | Role and boundary |
|---|---|
| [Gleam](https://github.com/gleam-lang/gleam) | hub, executors and Kumoren Engine on BEAM |
| [gleam_stdlib](https://github.com/gleam-lang/stdlib) | typed domain code and Dynamic decoders |
| [gleam_otp](https://github.com/gleam-lang/otp) | supervision and session actors |
| [Wisp](https://github.com/gleam-wisp/wisp) | HTTP handlers and middleware |
| [Mist](https://github.com/rawhat/mist) | HTTP server and SSE streaming |
| [Elixir](https://github.com/elixir-lang/elixir) | thin Oban and database FFI only |
| [Ecto](https://github.com/elixir-ecto/ecto) | shared Repo |
| [Ecto SQL](https://github.com/elixir-ecto/ecto_sql) | parameterized SQL, migrations and transaction boundary |
| [Postgrex](https://github.com/elixir-ecto/postgrex) | PostgreSQL driver behind Ecto SQL |
| [Oban OSS](https://github.com/oban-bg/oban) | schedules and jobs, no custom queue or paid extension |

Use one typed domain model in Gleam, not an Elixir application shell or a second
engine. `Oban.Worker` passes `Dynamic` payloads to Gleam decoders returning `Result`;
malformed payloads cannot dispatch. Bridge tests cover errors, exceptions and changes
to foreign representations. Keep parameterized SQL in `hub` and `Oban.insert` in
`oban` in one same-process `Repo.transaction` through Ecto SQL/Postgrex. Roll back
both on failure. Limit retries and fence domain transitions even on repeated delivery.
Hindsight has a separate database.

In the earlier comparison, Vue/Nuxt ranked highest for widgets (diffs, tables,
logs and charts). Its extra TypeScript toolchain and OpenAPI client were costs
we accepted to keep the browser independent of the backend. Lustre and LiveView
would replace the chosen SPA. A mixed application core would spread foreign tuple,
option and exception handling across business logic. Wisp/Mist instead serves HTTP
and multiplexed SSE to the existing UI, with cursor replay and HTTP-only mutations.

## 4. Memory stores

Compared in [ADR-0020](adr/0020-memory-layer.md): Hindsight (chosen), Mem0,
Graphiti/Zep, Letta, own layer on pgvector, and Unity Ontology as the model for
the organisation level.

## 5. Independent review

Google AI Mode threads used (answers kept outside the repository): reference
platforms with a "where the analogy breaks" turn; devil's-advocate review of
the template choice; registry, task layer and frontend; frontend and hub stack
with a devil's-advocate turn; memory with a "where will a team of three regret
this" turn; hybrid stack and Unity Ontology with a devil's-advocate turn;
critique of the previous commit (items 6–9, [ADR-0019](adr/0019-review-items-and-v1-guards.md)).
Claims from these threads were used only after checking against documentation
or code; several were corrected (for example, Hindsight does support deleting a
document with all memories derived from it, and Graphiti 1.0.1 is released, not
a release candidate).

## Knowledge Layer design sources

- [Databricks Unity Ontology](https://docs.databricks.com/aws/en/unity-ontology/) — typed business objects, relationships and actions. Ideas only; no code, assets, licence grant or runtime dependency.
- [Andrej Karpathy, LLM Wiki](https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f) — source-backed incremental wiki and lint. Ideas only; no code, assets, licence grant or runtime dependency.
- [Garry Tan, GBrain](https://github.com/garrytan/gbrain) — hybrid retrieval, graph and temporal evidence. Ideas only; no code, assets, licence grant or runtime dependency.