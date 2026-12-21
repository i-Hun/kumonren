# Reference platforms and similar systems

Input to the [specification](spec/README.md), checked on 20 December 2026 against
current docs and GitHub; decisions in [ADR-0015](adr/0015-reference-platforms.md).
Selection rule: **an outside company can install and run it itself, free, without
the vendor and without us**; otherwise it is dropped or an optional integration.

## 1. Mature self-hosted platforms

[JupyterHub](https://github.com/jupyterhub/jupyterhub) (BSD-3-Clause),
[Coder](https://github.com/coder/coder) (AGPL-3.0 + `enterprise/`),
[GitLab](https://gitlab.com/gitlab-org/gitlab) CE + Runner (MIT outside `ee/`),
[Backstage](https://github.com/backstage/backstage) (Apache-2.0),
[Databricks](https://docs.databricks.com/aws/en/getting-started/high-level-architecture) (SaaS) and
[Telegram Dictator](https://github.com/TelegramMessenger/Dictator) (MIT). Their paid
features (groups, SCIM, audit, custom roles) are free in Kumoren.

### 1.1 Mechanism → Kumoren: what we take

| Mechanism | Kumoren analogue | Verdict |
|---|---|---|
| server per user, templates, groups from IdP, autostop/dormancy | agent pod per agent (ADR-0001, ADR-0003), agent templates, OIDC teams, sleep/wake | take |
| idle-culler, PVC, scopes | snapshot to object store; `Authorizer` + turn tokens (ADR-0005) | adapt |
| runners by tags, job-lifetime token | executors by labels (ADR-0013), job grants | take |
| catalog entities with owners | registry records, knowledge as code (ADR-0020) | adapt |
| warm pools, single-process hub, group inheritance | — | not in v1 / do not copy |

### 1.2 Databricks: architecture patterns only

Both planes run at the customer (ADR-0013); compute dials out, no inbound ports;
service principals for team agents and jobs; admission policies and one hard cap
(§10); real-time `usage` and `audit_events`; one `Authorizer`. Not DBU billing.

### 1.3 Telegram Dictator: wrapping Hermes safely

No model key in the pod (ADR-0007); every tool through the hub with per-call policy
(ADR-0006, ADR-0019); `deny < confirm < allow`, the agent never approves itself;
unanswered approval = deny, `once` consumed on authorization; changes apply when idle;
data-only skills reviewed (ADR-0020); delegation depth ≤ 2 with inherited taint
([ADR-0023](adr/0023-synchronous-delegation-v1.md)).

## 2. Agent platforms, registries and building blocks

- **Use:** agentgateway (ADR-0006), LiteLLM core with telemetry off (ADR-0007), Hindsight and pgvector (ADR-0020), SeaweedFS; optional CloudNativePG, Kueue, Cedar.
- **Ideas only:** see §2.1; Multica is never bundled (ADR-0017); Orca shapes Workspace sessions only, not the Team board; Nacos registry model (ADR-0016); agent-sandbox an optional backend (ADR-0011). Plane: optional tracker over MCP.
- **Rejected:** Consul (BSL 1.1); Open WebUI, Dify, n8n, LobeHub (licence terms); Flowise (archived, open core); etcd, Temporal (PostgreSQL/Oban cover them, ADR-0018); ContextForge (overlaps agentgateway); CrewAI, Microsoft Agent Framework, Conductor (frameworks); Coder (ADR-0015).

### 2.1 Idea credits for release review

Keys match [§3.2](spec/03-components.md#32-full-provenance-table). Credits, not
dependencies; no reference grants code, UI, media, prompts or templates.
[Agent Planner, Schedules and Workspace](spec/19-workspace.md) (H38, H37, H40, U20)
are ours; Orca informs screen 24 only, Multica informs assignment only.

| Key | Idea source | Licence or reference terms | Scope |
|---|---|---|---|
| H22 | [JupyterHub 6.3.0](https://github.com/jupyterhub/jupyterhub) | BSD-3-Clause | lifecycle state machine and culler; no code |
| H23 | [Coder v2.39.7](https://github.com/coder/coder) | AGPL-3.0 (idea only, no code) | per-team runtime pin, autostop; no code or assets |
| H24 | [Databricks high-level architecture](https://docs.databricks.com/aws/en/getting-started/high-level-architecture) | Docs | two planes of [ADR-0013](adr/0013-control-and-compute-planes.md) |
| H27 | [Nacos AI resource model 3.3.1](https://github.com/alibaba/nacos/blob/develop/specs/en/ai/ai-resource-model-spec.md) | Apache-2.0 | immutable versions, labels, ETag, digest pinning ([ADR-0016](adr/0016-registry-in-hub-postgres.md)) |
| H28 | [Multica v0.17.0](https://github.com/multica-ai/multica) | Multica License (Apache-2.0 + additional conditions; idea only) | tasks, runs, reviews, human acceptance ([ADR-0017](adr/0017-task-workspace.md)) |
| H29 | [Multica v0.17.0](https://multica.ai/docs/agents) | Docs | mediated interaction only; H41 owns B02 |
| H31 | [Databricks system tables](https://docs.databricks.com/aws/en/admin/system-tables/) | Docs | usage rows by person, team, model, request |
| H34 | [GitLab Runner](https://docs.gitlab.com/runner/) | Docs | nothing in v1; job spec runner-neutral |
| U18 | [LibreChat](https://github.com/LibreChat-AI/LibreChat) | MIT | layout ideas; no code |
| U19 | [Dictator architecture](https://github.com/TelegramMessenger/Dictator/blob/main/docs/architecture.md) | MIT | approvals, mediated calls, limits, idle-only restarts; no code |
| R01 | [Hermes Agent](https://github.com/NousResearch/hermes-agent) | MIT | historical reference; no dependency ([ADR-0014](adr/0014-agent-runtime-hermes-python.md)) |
| R02 | [FreeHand](https://github.com/microsoft/FreeHand/blob/deb58939a78916349ffe50c50deeae555c7e770f/src/freehand/runtime/agent.py#L1869-L2000) | MIT (no code shipped) | model-directed action selection |
| K05 | [Databricks Unity Ontology](https://docs.databricks.com/aws/en/unity-ontology/) | 2026-12-20 consulted edition; rights unverified; no redistribution | typed objects, actions, dependencies |
| K06 | [Andrej Karpathy LLM Wiki](https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f) | 2026-12-20 consulted edition; rights unverified; no redistribution | linked drafts, citation lint |
| K07 | [Garry Tan GBrain](https://github.com/garrytan/gbrain) | 2026-12-20 consulted edition; rights unverified; no redistribution | hybrid retrieval, temporal evidence |
| K01 | [Unity Catalog ontology branch `b71d00c6`](https://github.com/unitycatalog/unitycatalog/tree/ontology) | Apache-2.0 | hub tables for domains, pages, snippets; no JVM service |
| U21 | [Orca v1.4.315](https://github.com/stablyai/orca) | MIT | parallel sessions, switching, steering only; not Team board, code or assets |
| A01 | [IETF draft](https://datatracker.ietf.org/doc/draft-ietf-httpapi-idempotency-key-header/) | IETF Trust (draft) | request identity |
| A02 | [RFC 7662](https://www.rfc-editor.org/rfc/rfc7662) | IETF Trust (specification) | active principal check |
| A03 | [RFC 7644](https://www.rfc-editor.org/rfc/rfc7644) | IETF Trust (specification) | SCIM, not in v1 |
| A04 | [Claude Code](https://docs.anthropic.com/en/docs/claude-code/iam) | Docs | permission modes only |
| A05 | [Cloak](https://github.com/danielberkompas/cloak) | MIT | envelope pattern |
| A06 | [MCP Registry v1.8.41](https://github.com/modelcontextprotocol/registry) | Apache-2.0 / MIT during relicensing | server.json shape |
| A07 | [Databricks compute policies](https://docs.databricks.com/aws/en/admin/clusters/policies) | Docs | required cost tags |
| A08 | [SLSA v1.0](https://slsa.dev/spec/v1.0/provenance) | Community Specification License 1.0 | provenance fields |
| A09 | [REUSE](https://reuse.software/spec/) | CC-BY-SA-4.0 (docs) | headers, licence files |
| A10 | [GitLab Omnibus](https://gitlab.com/gitlab-org/omnibus-gitlab) | MIT (core only) | packaging cadence |
| A11 | [GitLab charts](https://gitlab.com/gitlab-org/charts/gitlab) | MIT (core only) | chart versions |
| A12 | [GitLab](https://docs.gitlab.com/charts/installation/version_mappings/) | Docs | version map |
| A13 | [Backstage community plugins](https://github.com/backstage/community-plugins) | Apache-2.0 | compatibility declarations |
| A14 | [Kubernetes staging](https://github.com/kubernetes/kubernetes/tree/master/staging) | Apache-2.0 | single contract source |
| A15 | [Kubernetes](https://kubernetes.io/releases/version-skew-policy/) | Docs | compatibility window |
| A16 | [Grafana](https://github.com/grafana/grafana) | AGPL-3.0 (idea only) | when to merge back |
| A17 | [argo-helm](https://github.com/argoproj/argo-helm) | Apache-2.0 | independent chart releases |
| A18 | [Author’s notes 192](https://t.me/robofuture/192) | No reuse grant assumed | specialist vs project; no text |
| A19 | [Workflow demonstration](https://youtu.be/Cr7MtQMvYZY) | No reuse grant assumed | steering sessions |
| A20 | [Author’s notes 184](https://t.me/robofuture/184) | No reuse grant assumed | learning from outcomes |
| A21 | [Crew template](https://github.com/Rai220/crew_template) | No reuse grant assumed | role separation; no templates |
| A22 | [Vertical slices](https://www.jimmybogard.com/vertical-slice-architecture/) | Docs | one use case per change |
| A23 | [Hexagonal architecture](https://alistair.cockburn.us/hexagonal-architecture/) | Docs | ports for dependencies |

## 3. Hub and UI stack candidates

Gleam on BEAM OTP (Wisp, Mist; thin Elixir FFI for Oban and Ecto SQL); UI Vue 3,
Nuxt, Pinia ([ADR-0036](adr/0036-web-ui-vue-nuxt-pinia.md)). See the
[Gleam probe](spec/gleam-probe.md) and [Oban probe](spec/oban-probe.md).

## 4. Memory stores

Hindsight chosen over Mem0, Graphiti/Zep, Letta and own pgvector ([ADR-0020](adr/0020-memory-layer.md)).
Review-thread claims were used only after checking docs or code ([ADR-0019](adr/0019-review-items-and-v1-guards.md)).
