# 3. Components and technologies, provenance map, licences, versions

[HTTP, actor and candidate assessment](gleam-probe.md) and [Oban transaction probe](oban-probe.md)
separate executed checks from candidate evaluation. Evaluate llm_wire and Relay inside
adapters only, not as alternative gateways or already qualified dependencies.

[Agent Planner, Schedules, Kumoren Workspace and Team board](19-workspace.md)
answer different questions: one agent’s private queue, all authorized crons, parallel
project sessions and shared assignments respectively. Workspace opens through the Hub;
it is neither a filesystem nor a second scheduler. [Orca](https://orca.dev/) informs
session UX only; Multica informs the Team board only.

Purpose. This chapter lists every building block of Kumoren v1 and states
where it comes from: taken as is, taken and extended, taken only as an idea, or
written by us without a reference. It separates the core we adopt from the
adapters we write and from the ideas we borrow, gives a verified URL and
licence for every referenced component, and defines how versions, images and
licences are pinned and checked. It closes review B15 and answers the
provenance wishes of review §4. The full table in section 3.2 is the source the
integrator copies into the specification index.

## 3.1 Provenance modes

The modes are defined in [ADR-0035](../adr/0035-provenance-modes.md). The exact
labels are binding; no other label may appear in the table.

| Mode | Meaning | What the row must contain | Who owns updates |
|---|---|---|---|
| **adopt** | Upstream code or a published protocol taken as is, unmodified, version pinned | URL of the upstream, licence, pinned version or commit in the release manifest | we bump the pin; upstream owns the code |
| **adopt+extend** | Upstream taken and extended only through its public extension points (plugins, hooks, extensions, JS hooks) or through patches we also send upstream | URL, licence, the named extension point, and a row of our own for the extension code | upstream owns the core; we own the extension and re-test it on every bump |
| **idea** | Only the model, vocabulary or design idea is taken; all code is ours; no upstream code, assets or UI resources are copied | URL of the primary source (repository, specification or documentation page), licence of that source, what exactly is borrowed | we own the code; the source is credited in this table |
| **own** | Our own design and code with no external reference | "own, specified in this spec"; URL = the spec chapter that defines it | we own it |

Rules:

1. A component that is both adopted and extended appears as two rows: the
   upstream (adopt or adopt+extend) and our extension (own). This keeps the
   line between upstream core and our adapter visible, as review §4 asks.
2. Rows with mode **own** link to the spec chapter that defines the
   component; no row has an empty URL. Every external has a URL that was checked to resolve at the time of writing
   (20 December 2026).
3. The Licence column names the SPDX identifier where one exists. "Docs" means
   the reference is a documentation page of a product, used only as an idea;
   no code is taken, so its licence does not propagate.
4. A protocol (OIDC, MCP, S3 API, OTLP) is listed as **adopt**: we implement
   or consume it without changing it.
5. Optional components are marked "option" in the Component column; they are
   never required for a v1 install.

## 3.2 Full provenance table

One row per component. Rows are grouped by layer in the order of the planes:
hub, UI, data, agent runtime, memory and knowledge, gateways, identity,
compute, delivery, channels, observability.

| Layer | Component | Mode | Reference | URL | Licence | What we write |
|---|---|---|---|---|---|---|
| Hub | Erlang/OTP runtime | adopt | Erlang/OTP | https://github.com/erlang/otp | Apache-2.0 | nothing; pinned in the release image |
| Hub | Gleam | adopt | Gleam | https://github.com/gleam-lang/gleam | Apache-2.0 | hub, executors and Kumoren Engine on BEAM |
| Hub | glubsub | adopt | glubsub 1.2.0 | https://hexdocs.pm/glubsub/ | Apache-2.0 | local hints only; no distributed Erlang |
| Hub | gleam_stdlib | adopt | gleam_stdlib | https://github.com/gleam-lang/stdlib | Apache-2.0 | typed domain code and Dynamic decoders |
| Hub | gleam_otp | adopt | gleam_otp | https://github.com/gleam-lang/otp | Apache-2.0 | supervision and session actors |
| Hub | Wisp | adopt | Wisp | https://github.com/gleam-wisp/wisp | Apache-2.0 | HTTP handlers and middleware |
| Hub | Mist | adopt | Mist | https://github.com/rawhat/mist | Apache-2.0 | HTTP server and SSE streaming |
| Hub | Elixir | adopt | Elixir | https://github.com/elixir-lang/elixir | Apache-2.0 | thin Oban and database FFI only |
| Hub | Ecto | adopt | Ecto | https://github.com/elixir-ecto/ecto | Apache-2.0 | shared Repo |
| Hub | Ecto SQL | adopt | Ecto SQL | https://github.com/elixir-ecto/ecto_sql | Apache-2.0 | parameterized SQL, migrations and transaction boundary |
| Hub | Postgrex | adopt | Postgrex | https://github.com/elixir-ecto/postgrex | Apache-2.0 | PostgreSQL driver behind Ecto SQL |
| Hub | gleam_erlang | adopt | gleam_erlang | https://github.com/gleam-lang/erlang | Apache-2.0 | BEAM interop |
| Hub | gleam_json | adopt | gleam_json | https://github.com/gleam-lang/json | Apache-2.0 | wire formats |
| Hub | gleam_http | adopt | gleam_http | https://github.com/gleam-lang/http | Apache-2.0 | typed requests and responses |
| Hub | Oban (open-source edition only) | adopt | Oban | https://github.com/oban-bg/oban | Apache-2.0 | queues for jobs, schedules, sweepers; no paid Oban Pro features |
| Hub | Oban and database FFI | own | own, specified in this spec | [04-planes-and-contracts.md](04-planes-and-contracts.md) | Apache-2.0 (ours) | typed workers, transaction boundary, domain fences and error mapping |
| Hub | Kubernetes API | adopt | Kubernetes | https://kubernetes.io/docs/reference/kubernetes-api/ | Docs (protocol) | typed HTTP client for namespace-scoped pod create/watch/delete and Job operations |
| Hub | OIDC relying party library | adopt | oidcc | https://github.com/erlef/oidcc | Apache-2.0 | login flow, token validation, discovery checks in preflight |
| Hub | Session actor, mailbox, turn scheduling | own | own, specified in this spec | [04-planes-and-contracts.md](04-planes-and-contracts.md) | Apache-2.0 (ours) | one process per active agent, ordered mailbox, `turns:next` API |
| Hub | Leadership, epoch-checked mutations | own | own, specified in this spec | [04-planes-and-contracts.md](04-planes-and-contracts.md) | Apache-2.0 (ours) | dedicated direct connection for leadership and LISTEN, epoch check before every mutation ([chapter 4](04-planes-and-contracts.md)) |
| Hub | Checkpoints and resume (`pending_approval`, `pending_job`, `pending_call`) | own | own, specified in this spec | [04-planes-and-contracts.md](04-planes-and-contracts.md) | Apache-2.0 (ours) | checkpoint records, resume, job↔checkpoint join ([chapter 10](10-models-and-compute.md)) |
| Hub | Wake, sleep and idle culling of agent pods | idea | JupyterHub spawner and idle culler | https://github.com/jupyterhub/jupyterhub | BSD-3-Clause | lifecycle state machine and culler in the hub; no JupyterHub code |
| Hub | Workspace lifecycle, autostop, templates per team | idea | Coder | https://github.com/coder/coder | AGPL-3.0 (idea only, no code) | per-team runtime pin and autostop settings; no Coder code or assets |
| Hub | Control plane / compute plane split | idea | Databricks high-level architecture | https://docs.databricks.com/aws/en/getting-started/high-level-architecture | Docs | the two-plane boundary of [ADR-0013](../adr/0013-control-and-compute-planes.md) |
| Hub | `Authorizer`, RBAC tables, grants | own | own, specified in this spec | [04-planes-and-contracts.md](04-planes-and-contracts.md) | Apache-2.0 (ours) | `check(principal, action, resource, context)`, roles, offline grants, break-glass |
| Hub | Turn token minting (JWT 1–5 min) | own | own, specified in this spec | [04-planes-and-contracts.md](04-planes-and-contracts.md) | Apache-2.0 (ours) | claims, signing keys, rotation, per-hop narrowing |
| Hub | Registry of skills, MCP servers, profiles | idea | Nacos AI resource model | https://github.com/alibaba/nacos/blob/develop/specs/en/ai/ai-resource-model-spec.md | Apache-2.0 | immutable versions, labels, ETag, digest pinning, profile resolution ([ADR-0016](../adr/0016-registry-in-hub-postgres.md)) |
| Hub | Task workspace (board) | idea | Multica — agents as assignees | https://github.com/multica-ai/multica | Multica License (Apache-2.0 + additional conditions; idea only) | tasks, runs, reviews, acceptance by a human ([ADR-0017](../adr/0017-task-workspace.md)) |
| Hub | Agent-to-agent delegation | idea | Multica agent interaction; Dictator call limits | https://multica.ai/docs/agents | Docs | the B02 contract: synchronous call, intersection of rights, depth ≤ 2, payer, audit — none of these guarantees is attributed to the sources |
| Hub | Approval card and approval scopes | own | own, specified in this spec | [04-planes-and-contracts.md](04-planes-and-contracts.md) | Apache-2.0 (ours) | one card for web and Mattermost, `once` or bounded `session`; `always` managed separately ([chapter 5](05-identity-and-security.md)) |
| Hub | Quota reservation and settlement, usage table | idea | Databricks system tables | https://docs.databricks.com/aws/en/admin/system-tables/ | Docs | usage rows by person, team, model, request id; reservation before, settlement after |
| Hub | Audit table and stream | own | own, specified in this spec | [04-planes-and-contracts.md](04-planes-and-contracts.md) | Apache-2.0 (ours) | decisions, chain ids, masked fields, retention setting |
| Hub | Executor interface, `kubernetes` and `local` executors | own | own, specified in this spec | [04-planes-and-contracts.md](04-planes-and-contracts.md) | Apache-2.0 (ours) | modules of the hub release that run `kumoren.dev/job/v1` |
| Hub | Pull runner protocol (later, out of v1) | idea | GitLab Runner | https://docs.gitlab.com/runner/ | Docs | nothing in v1; the job spec stays runner-neutral |
| UI | TypeScript | adopt | TypeScript | https://github.com/microsoft/TypeScript | Apache-2.0 | all `kumoren-ui` code, strict mode ([chapter 17](17-web-ui.md)) |
| UI | Vue 3 | adopt | Vue | https://github.com/vuejs/core | MIT | component model and reactivity of `kumoren-ui` |
| UI | Nuxt (SPA mode, `ssr: false`) | adopt | Nuxt | https://github.com/nuxt/nuxt | MIT | routing, build and modules; output is a static bundle served by the hub |
| UI | Pinia | adopt | Pinia | https://github.com/vuejs/pinia | MIT | view and cache state only; the hub is the source of truth |
| UI | Nuxt UI | adopt | Nuxt UI | https://github.com/nuxt/ui | MIT | layout, forms, tables, modals, chat components |
| UI | Reka UI (under Nuxt UI) | adopt | Reka UI | https://github.com/unovue/reka-ui | MIT | accessible primitives |
| UI | TanStack Virtual | adopt | TanStack Virtual | https://github.com/TanStack/virtual | MIT | virtualised log view and 500-row tables |
| UI | Server-Sent Events | adopt | SSE | https://html.spec.whatwg.org/multipage/server-sent-events.html | Web standard | Fetch stream, per-topic cursors, presence, backoff |
| UI | openapi-typescript and openapi-fetch | adopt | openapi-typescript | https://github.com/openapi-ts/openapi-typescript | MIT | types and typed client generated from the hub OpenAPI document |
| UI | CodeMirror 6 merge view | adopt | CodeMirror | https://code.haverbeke.berlin/codemirror/merge | MIT | diff views and the knowledge draft editor |
| UI | markdown-it | adopt | markdown-it | https://github.com/markdown-it/markdown-it | MIT | Markdown rendering, raw HTML disabled |
| UI | DOMPurify | adopt | DOMPurify | https://github.com/cure53/DOMPurify | MPL-2.0 or Apache-2.0 (Apache-2.0 chosen) | sanitising every HTML string |
| UI | `@nuxtjs/i18n` | adopt | Nuxt i18n | https://github.com/nuxt-modules/i18n | MIT | message catalogues |
| UI | Vitest, Nuxt test utils | adopt | Vitest; Nuxt test utils | https://github.com/vitest-dev/vitest, https://github.com/nuxt/test-utils | MIT | unit and component tests |
| UI | Playwright, axe-core | adopt | Playwright; axe-core | https://github.com/microsoft/playwright, https://github.com/dequelabs/axe-core | Apache-2.0; MPL-2.0 | end-to-end and accessibility tests (test-time only) |
| UI | oasdiff (CI) | adopt | oasdiff | https://github.com/oasdiff/oasdiff | Apache-2.0 | breaking-change check alongside our HTTP conformance tests against canonical YAML |
| UI | Screens, stores, event client, log view, approval card, Markdown pipeline configuration, user schedules | own | own, specified in this spec | [17-web-ui.md](17-web-ui.md) | Apache-2.0 (ours) | the screens of [chapter 2](02-roles-and-journeys.md) in `kumoren-ui` |
| UI | Chat interaction patterns (streaming, tool blocks, stop) | idea | LibreChat | https://github.com/LibreChat-AI/LibreChat | MIT | layout and interaction ideas; no LibreChat code |
| UI | Confirmation and call-limit patterns | idea | Dictator architecture | https://github.com/TelegramMessenger/Dictator/blob/main/docs/architecture.md | MIT | ideas for approval prompts and bounded calls; no code |
| Data | PostgreSQL 16+ | adopt | PostgreSQL | https://www.postgresql.org/docs/ | PostgreSQL | schemas `hub` and `oban` in one database, Hindsight in its own database ([chapter 13](13-operations-and-recovery.md)) |
| Data | pgvector | adopt | pgvector | https://github.com/pgvector/pgvector | PostgreSQL | nothing; used by Hindsight and the knowledge search |
| Data | CloudNativePG (option, bundled database) | adopt | CloudNativePG | https://github.com/cloudnative-pg/cloudnative-pg | Apache-2.0 | `Cluster` manifests in the chart; operator and CRDs installed beforehand by a cluster-admin step |
| Data | S3 API (object store protocol) | adopt | Amazon S3 API | https://docs.aws.amazon.com/AmazonS3/latest/API/Welcome.html | Docs (protocol) | snapshot, artifact, log and backup layout; hub only; require version operations and probes in chapter 12 |
| Data | SeaweedFS (option, bundled object store for pilots and single node) | adopt | SeaweedFS | https://github.com/seaweedfs/seaweedfs | Apache-2.0 | chart values; production uses the customer's S3 |
| Data | Kubernetes Secrets | adopt | Kubernetes Secrets | https://kubernetes.io/docs/concepts/configuration/secret/ | Apache-2.0 | master key reference, IdP client secret, database credentials |
| Data | External Secrets Operator (option) | adopt | External Secrets | https://github.com/external-secrets/external-secrets | Apache-2.0 | documented values only; Kumoren does not require it |
| Data | KMS adapter and key wrapping | own | own, specified in this spec | [05-identity-and-security.md](05-identity-and-security.md) | Apache-2.0 (ours) | wrap/unwrap of the master key; file key in single-node mode |
| Agent runtime | Hermes Agent | idea | Hermes Agent | https://github.com/NousResearch/hermes-agent | MIT | historical functional reference only; no dependency ([ADR-0014](../adr/0014-agent-runtime-hermes-python.md)) |
| Agent runtime | Minimal reasoning loop | idea | FreeHand | https://github.com/microsoft/FreeHand/blob/deb58939a78916349ffe50c50deeae555c7e770f/src/freehand/runtime/agent.py#L1869-L2000 | MIT (no code shipped) | model-directed context and action selection, not an extension API |
| Agent runtime | SQLite | adopt | SQLite | https://sqlite.org/copyright.html | Public domain | disposable local cache only; never hub or recovery state |
| Agent runtime | Kumoren Engine (`kumoren-runtime`) | own | own, specified in this spec | [06-hermes-lifecycle.md](06-hermes-lifecycle.md) | Apache-2.0 (ours) | Gleam/OTP turn loop, gateway clients, checkpoint protocol and `compute` tools |
| Agent runtime | Terminal backend and `terminal` container | own | own, specified in this spec | [06-hermes-lifecycle.md](06-hermes-lifecycle.md) | Apache-2.0 (ours) | file boundary, no turn token, no listening sockets; the pod's shared network namespace is not the boundary ([chapter 6](06-hermes-lifecycle.md)) |
| Agent runtime | Snapshot and restore protocol | own | own, specified in this spec | [13-operations-and-recovery.md](13-operations-and-recovery.md) | Apache-2.0 (ours) | two archives `home` and `work`, one manifest with generation, pointer after both digests; hub signs filtered restore views |
| Agent runtime | Engine memory client | own | own, specified in this spec | [06-hermes-lifecycle.md](06-hermes-lifecycle.md) | Apache-2.0 (ours) | explicit typed calls to the hub memory API |
| Memory | Hindsight memory service | adopt | Hindsight | https://github.com/vectorize-io/hindsight | MIT | nothing in Hindsight; runs behind the hub ([ADR-0020](../adr/0020-memory-layer.md)) |
| Memory | Hindsight tenant and operation validator extensions | own | own, specified in this spec | [08-memory-and-knowledge.md](08-memory-and-knowledge.md) | Apache-2.0 (ours) | `TenantExtension` (hub-signed requests only), `OperationValidatorExtension` (banks, tags, operations from claims) |
| Memory | Hub memory API, ACL filter, proposals, steward flow | own | own, specified in this spec | [08-memory-and-knowledge.md](08-memory-and-knowledge.md) | Apache-2.0 (ours) | `prefetch`, `retain`, `propose`, `forget`, `export`; provenance and ACL intersection ([chapter 8](08-memory-and-knowledge.md)) |
| Memory | Embedding model `multilingual-e5-small` | adopt | intfloat/multilingual-e5-small | https://huggingface.co/intfloat/multilingual-e5-small | MIT | nothing; weights digest and licence recorded in the release manifest |
| Memory | Reranker FlashRank | adopt | FlashRank | https://github.com/PrithivirajDamodaran/FlashRank | Apache-2.0 | nothing; model file digest in the manifest |
| Knowledge | Ontology of knowledge pages (pages, snippets, owners, domains) | idea | Unity Catalog ontology branch, pinned commit `b71d00c6` | https://github.com/unitycatalog/unitycatalog/tree/ontology | Apache-2.0 | hub tables for domains, pages, snippets; no JVM service is run |
| Knowledge | Governed pages, git store, `knowledge` MCP server | own | own, specified in this spec | [08-memory-and-knowledge.md](08-memory-and-knowledge.md) | Apache-2.0 (ours) | publish/draft flow, git commits of published versions, search tool |
| Knowledge | Connectors (Markdown, git) | own | own, specified in this spec | [08-memory-and-knowledge.md](08-memory-and-knowledge.md) | Apache-2.0 (ours) | sync into `o:` banks with source ACL tags; fail-safe on mass removal |
| Gateways | LiteLLM proxy (MIT core only) | adopt+extend | LiteLLM, extended through custom auth and callback hooks | https://github.com/BerriAI/litellm | MIT (core); `enterprise/` directory excluded from the build | routes to registered model endpoints; no enterprise code is built or shipped |
| Gateways | Kumoren model gateway hook | own | own, specified in this spec | [10-models-and-compute.md](10-models-and-compute.md) | Apache-2.0 (ours) | turn token check, model policy, reservation before request, settlement after, actual route to audit |
| Gateways | agentgateway (MCP gateway) | adopt | agentgateway | https://github.com/agentgateway/agentgateway | Apache-2.0 | configuration only: JWT validation, routing, enforcement of claims; no second policy |
| Gateways | Model Context Protocol | adopt | MCP specification | https://modelcontextprotocol.io/ | Apache-2.0 (new contributions; older parts MIT) | MCP servers and the catalog speak it unchanged |
| Gateways | MCP hub: vault, catalog, `search → describe → call`, output truncation | own | own, specified in this spec | [09-registry-skills-mcp.md](09-registry-skills-mcp.md) | Apache-2.0 (ours) | credential vault, catalog of tools, profiles per agent ([ADR-0006](../adr/0006-mcp-hub.md)) |
| Gateways | Egress proxy (default proposed: Smokescreen) | adopt | Smokescreen | https://github.com/stripe/smokescreen | MIT | allow-list by domain name per agent profile and job; final choice confirmed in [chapter 11](11-company-infrastructure.md) |
| Identity | OpenID Connect Core 1.0 | adopt | OpenID Foundation | https://openid.net/specs/openid-connect-core-1_0.html | Docs (specification) | nothing; the company IdP is the default issuer |
| Identity | Keycloak (option, bundled IdP) | adopt | Keycloak | https://github.com/keycloak/keycloak | Apache-2.0 | realm import with groups claim; only where the company has no OIDC IdP |
| Identity | `IdpStatus` adapter and background start check | own | own, specified in this spec | [05-identity-and-security.md](05-identity-and-security.md) | Apache-2.0 (ours) | status and groups query before every background start, retry and continuation |
| Identity | Offline grants, break-glass, service agent ownership | own | own, specified in this spec | [05-identity-and-security.md](05-identity-and-security.md) | Apache-2.0 (ours) | grant records, revocation, owner reassignment ([chapter 5](05-identity-and-security.md)) |
| Compute | Kubernetes (pods, Jobs, NetworkPolicy, RuntimeClass) | adopt | Kubernetes | https://github.com/kubernetes/kubernetes | Apache-2.0 | manifests created by the hub; no operator and no CRDs of our own ([ADR-0011](../adr/0011-install-helm-without-operator.md)) |
| Compute | Kubernetes Jobs as job backend | adopt | Kubernetes Job | https://kubernetes.io/docs/concepts/workloads/controllers/job/ | Apache-2.0 | job pod template with limits, deadline, artifacts upload |
| Compute | Job spec `kumoren.dev/job/v1` | own | own, specified in this spec | [10-models-and-compute.md](10-models-and-compute.md) | Apache-2.0 (ours) | schema, validation, events, operation key ([chapter 10](10-models-and-compute.md)) |
| Compute | Podman (rootless, single-node `local` executor) | adopt | Podman | https://github.com/podman-container-tools/podman | Apache-2.0 | calls of the `local` executor |
| Compute | gVisor (option, `runtimeClassName`) | adopt | gVisor | https://github.com/gvisor/gvisor | Apache-2.0 | nothing; RuntimeClass name passed in values and checked by a probe pod |
| Compute | Kata Containers (option, `runtimeClassName`) | adopt | Kata Containers | https://github.com/kata-containers/kata-containers | Apache-2.0 | nothing; same as gVisor |
| Delivery | Helm | adopt | Helm | https://github.com/helm/helm | Apache-2.0 | nothing in Helm |
| Delivery | Kumoren umbrella chart | own | own, specified in this spec | [12-installation.md](12-installation.md) | Apache-2.0 (ours) | chart, values schema, hooks for preflight and postflight |
| Delivery | Docker Compose (single-node mode) | adopt | Docker Compose | https://github.com/docker/compose | Apache-2.0 | `compose.yaml` for single node |
| Delivery | Installer CLI, preflight, postflight, reconcile | own | own, specified in this spec | [12-installation.md](12-installation.md) | Apache-2.0 (ours) | one scenario shared by CLI and Helm ([chapter 12](12-installation.md)) |
| Channels | Mattermost REST and WebSocket API | adopt | Mattermost API | https://developers.mattermost.com/api-documentation/ | Docs (API); the server itself is run by the customer | nothing; the server is not shipped by Kumoren |
| Channels | Mattermost channel adapter | own | own, specified in this spec | [07-team-agents-and-tasks.md](07-team-agents-and-tasks.md) | Apache-2.0 (ours) | threads, approval card, OAuth account link, event dedup |
| Observability | OpenTelemetry (OTLP, Erlang SDK) | adopt | OpenTelemetry | https://github.com/open-telemetry/opentelemetry-erlang | Apache-2.0 | spans and metrics in hub and runtime; export to the customer's backend |
| Observability | Prometheus metrics format | adopt | Prometheus | https://github.com/prometheus/prometheus | Apache-2.0 | `/metrics` endpoints of hub and gateways; no bundled Prometheus server |
| Observability | ClickHouse (later, option) | adopt | ClickHouse | https://github.com/ClickHouse/ClickHouse | Apache-2.0 | nothing in v1; OTLP export is enough |
| Observability | Eval harness, regression gate, release criteria | own | own, specified in this spec | [14-performance-and-quality.md](14-performance-and-quality.md) | Apache-2.0 (ours) | eval sets for skills and runtime upgrades ([chapter 14](14-performance-and-quality.md)) |

The table is the component inventory. Count by mode from its rows, not from a separate total.

## 3.3 Core, adapter and idea per layer

The table is flat; this section states, layer by layer, where the boundary
between adopted core and our code lies, which extension point we use, and who
updates what. This is the "extension is not a fork" requirement of review §4.

### 3.3.1 Hub

The hub is our code on adopted libraries. Nothing in the hub depends on a
fork. The libraries are pinned by `manifest.toml` and the bridge `mix.lock`; both are part of the
release manifest. The adopted Oban is the open-source edition; a contributor
who adds a dependency on a paid Oban feature breaks the build check in 3.5.
The [Gleam probe](gleam-probe.md) records exact versions; the [Oban probe](oban-probe.md)
covers the bridge. Elixir `Oban.Worker` passes untrusted `Dynamic` arguments to a
Gleam decoder returning `Result`; reject malformed payloads without effects. Map
permanent errors to discard and transient failures to bounded retry. The only DB
bridge is Ecto SQL/Postgrex: run parameterized domain SQL and `Oban.insert` on the
same Repo in one process inside one `Repo.transaction`; explicitly roll back on
either error. No spawned task, second driver or custom queue. `hub` and `oban` are
schemas of that database. Delivery can repeat: fence domain writes by current epoch,
operation identity and expected state, never by job uniqueness alone.
The session actor, leadership with epoch, checkpoints and the `Authorizer` are
own, no reference. The lifecycle ideas from JupyterHub and Coder and the plane
split from Databricks are credited, but none of their code is taken; Coder is
AGPL-3.0, so any contributor who copies code from it violates this table and
the licence policy.

### 3.3.2 UI

The web UI is the separate SPA `kumoren-ui` (owner decision 9,
[ADR-0036](../adr/0036-web-ui-vue-nuxt-pinia.md), [chapter 17](17-web-ui.md)).
Every UI library is **adopt**: used unmodified through its public API, pinned
by the lockfile. Phoenix LiveView, listed here before 20 December 2026, is no
longer used. Any new third-party JS library becomes its own adopt row with
URL and licence before the release; licences are re-checked at every lockfile
bump (open item in section 3.9).

### 3.3.3 Data

PostgreSQL and pgvector are adopted. Bundled CloudNativePG is an option; its
operator and CRDs are a cluster-admin step performed before the Kumoren
install, because the namespace role of the Kumoren install cannot create
CRDs (review B12). The object store is reached only through the S3 API. For
pilots and single node, SeaweedFS (Apache-2.0) is the bundled option. MinIO is
not used (section 3.4).
Only the hub speaks S3, including during installation. Normal access excludes version
administration. Scope restore (`ListBucketVersions`, `GetObjectVersion`) and purge
(`ListBucketVersions`, `DeleteObjectVersion`) to authorized prefixes and objects.
A dedicated hub probe role exercises both plus current-object operations on an
isolated test prefix: write twice, read the old version, delete both by ID and
verify no versions or markers remain. Diagnose each missing permission separately.

### 3.3.4 Agent runtime

Kumoren Engine is **own** from v1, not a wrapper. Hermes is a historical functional
reference only ([historical probe](hermes-probe.md)): no embedding, fork, second engine, third-party hooks or plugins, or
self-update. The model chooses strategy and working context; full results are stored
separately with ACLs. The platform enforces immutable audit, budgets, approvals and
checkpoints independent of the model. Users select and may request a model change;
there is no default or silent fallback.

`KUMOREN_HOME=/home/agent/.kumoren` is private. Trusted `config.yaml` is read-only;
skills are data, not programs. Local SQLite `state.db` is disposable and excluded
from recovery. The hub verifies the original snapshot, filters it before pod delivery
and signs the view with the source manifest digest, generation, exclusions and output
digests. Recheck ACLs at delivery; unknown denies. No original goes to the pod.

The platform team pins Engine images by digest globally or per team. Gate each change
on replay, continuation and eval tests ([chapter 6](06-hermes-lifecycle.md),
[chapter 14](14-performance-and-quality.md)).

| Component | Pinned at | Extension point used | Our code | Owner of upgrades |
|---|---|---|---|---|
| Kumoren Engine (own) | runtime image digest | Runtime API v1 | `kumoren-runtime` | platform team; eval gate before global rollout |
| Hindsight | release tag (v1.3.3 at the time of [ADR-0020](../adr/0020-memory-layer.md)) and image digest | tenant extension, operation validator extension | two extensions, hub memory API | platform team; migrations as a separate step |
| LiteLLM | release tag and image digest; build from MIT core only | custom auth hook, success and failure callbacks | Kumoren model gateway hook | platform team; quota tests before rollout |
| agentgateway | release tag and image digest | configuration (JWT providers, routes, authorization rules) | hub implements the ExtMcp protocol; no gateway fork | platform team |
| Nuxt, Nuxt UI, Vue, Pinia | UI lockfile | Nuxt modules, Nuxt UI theme and slots | `kumoren-ui` | UI maintainers; tests of [chapter 17](17-web-ui.md#1711-testing) before each bump |

### 3.3.5 Memory and knowledge

Hindsight is **adopt**: our tenant and validator extensions use its public
extension interfaces and are separate own rows. If a future Hindsight
version requires a patch for the extensions, the Hindsight row changes to
**adopt+extend**, as review §4 asks. Agent pods never reach Hindsight; the hub
resolves banks from the turn token. Embedding weights and reranker files are
adopted artifacts with a URL, licence and digest in the release manifest; a
change of embedding model is a re-embed into a new bank version.

The knowledge layer is an **idea** from the Unity Catalog ontology branch,
pinned at commit `b71d00c6` (16 December 2026): domains, pages, snippets,
owners and statuses are modelled after it in hub tables. Kumoren does not run
the Unity Catalog server (a JVM service with its own identity and storage);
review §5 asked not to run it for the pilot.

### 3.3.6 Gateways

LiteLLM is **adopt+extend**: the proxy is built only from the MIT-licensed
part of the repository; the `enterprise/` directory is excluded and a build
check fails if any file from it ends up in the image. Our hook enforces the
turn token, model policy, quota reservation and settlement. In the company
profile the gateway is mandatory and has no bypass ([chapter 10](10-models-and-compute.md)).
agentgateway is **adopt** and only enforces claims that the hub has put into
the turn token; it does not carry a second independent policy. The egress
proxy product was not chosen in the architecture; this chapter proposes
Smokescreen (MIT) as the default because it filters by host name with an
allow-list and is a single static binary; chapter 11 confirms or replaces it
before the first install.

### 3.3.7 Identity, compute, delivery, channels, observability

OIDC is the adopted protocol; the company IdP is the default issuer and
Keycloak an option. The `IdpStatus` adapter, offline grants and break-glass are
own. Compute uses Kubernetes primitives and Podman as adopted; the job spec and
both executors are own. gVisor and Kata are options selected by
`runtimeClassName`, never defaults. Helm and Compose are adopted; the chart,
CLI, preflight and postflight are own. Mattermost is reached only through its
public API; the customer runs the server. Observability adopts OTLP and the
Prometheus exposition format; the audit log and eval harness are own.

## 3.4 Considered and not used

These components were evaluated or proposed and are not part of v1. They are
listed so that nobody re-adds them silently. Platform-level comparisons are in
[references.md](../references.md) and are not repeated here.

| Component | URL | Licence | Decision | Reason |
|---|---|---|---|---|
| MinIO | https://github.com/minio/minio | AGPL-3.0 | not used | AGPL-3.0 object store and the repository is archived (read-only) as of the time of writing; Kumoren does not bundle AGPL stores; SeaweedFS is the bundled option |
| Multica server (running it) | https://github.com/multica-ai/multica | Multica License: Apache-2.0 plus additional conditions on hosted or embedded commercial use and branding; `ee/` directories under separate terms | idea only | its additional conditions cannot be passed on to every company that installs Kumoren; no code, UI resources or assets are copied |
| Unity Catalog server | https://github.com/unitycatalog/unitycatalog | Apache-2.0 | idea only | a second stateful JVM service with its own identity; the ontology model is enough |
| Nacos server | https://github.com/alibaba/nacos | Apache-2.0 | idea only | the registry is a hub module in PostgreSQL ([ADR-0016](../adr/0016-registry-in-hub-postgres.md)) |
| Cedar policy engine | https://github.com/cedar-policy/cedar | Apache-2.0 | later | own RBAC behind the `Authorizer` covers v1; the interface keeps the seam |
| Kueue | https://github.com/kubernetes-sigs/kueue | Apache-2.0 | later | Oban queues and hub quotas cover v1 |
| agent-sandbox | https://github.com/kubernetes-sigs/agent-sandbox | Apache-2.0 | later option | hardened `terminal` containers plus optional RuntimeClass cover v1; adding a CRD-based controller conflicts with "Helm without operator" |
| Envoy AI Gateway | https://github.com/envoyproxy/ai-gateway | Apache-2.0 | rejected alternative | LiteLLM with our hook already gives OpenAI compatibility, routing and callbacks; the repository now redirects to a renamed project, which is an additional stability risk |
| Backstage | https://github.com/backstage/backstage | Apache-2.0 | no v1 integration | review §4 allows Backstage only as an integration of an existing catalogue; the pilot has none; a later importer may read it |
| GitLab Runner | https://docs.gitlab.com/runner/ | MIT | idea, later | pull runners are out of v1 (chapter 1, section 1.6) |
| Bundled ClickHouse and collector | https://github.com/ClickHouse/ClickHouse | Apache-2.0 | later | second stateful system; OTLP to the customer's backend is enough |

## 3.5 Licence policy and supply chain

1. **Allowed licences for shipped code:** Apache-2.0, MIT, BSD-2/3-Clause,
   PostgreSQL, ISC, MPL-2.0 (file-level, unmodified). Anything else needs an
   ADR.
2. **Not shipped:** AGPL, SSPL, BSL, "source-available", Elastic, and any
   licence with field-of-use or hosting conditions, including the Multica
   License and the LiteLLM enterprise directory. Such projects may be
   **idea** rows only.
3. **No closed packages.** A clean build from the public repository with no
   access to private registries must succeed; CI runs it on every release
   branch (review §4: "check a clean build without closed packages").
4. **Per image:** the release manifest lists for every image its digest,
   licence summary, SBOM (SPDX or CycloneDX), the list of bundled model files
   with URL, licence and digest, and the way to disable its outbound calls.
5. **Outbound calls off by default:** LiteLLM telemetry, Hindsight
   update or analytics calls, Helm chart update checks and any SDK telemetry
   are disabled by configuration; postflight checks that no outbound
   connection leaves the egress proxy except to allow-listed names.
6. **Licence scan in CI:** dependencies from Gleam manifests, the bridge `mix.lock`,
   the UI lockfile and the Hindsight and LiteLLM images are
   compared with the allowed list; an unknown licence fails the build.
7. **Copied code is forbidden for idea rows.** Reviewers check that no file
   in an idea-derived module carries a foreign copyright header or matches
   the referenced repository (similarity check on new modules in CI).

## 3.6 Versions and pinning

| Artifact | Pinned by | Recorded in | Changed by |
|---|---|---|---|
| Hub release (Gleam and bridge) | `manifest.toml`, `mix.lock` and image digest | release manifest | hub maintainers through a normal release |
| Runtime image (Kumoren Engine) | image digest | runtime manifest, per-team pin in the hub | runtime rollout with eval gate ([chapter 6](06-hermes-lifecycle.md)) |
| Hindsight, LiteLLM, agentgateway, egress proxy | release tag and image digest | chart values and release manifest | platform team, with the tests listed in 3.3.4 |
| Embedding and reranker models | file digest | release manifest | re-embed into a new bank version |
| Idea sources | commit or version at the time of borrowing (Unity Catalog ontology `b71d00c6`; Multica v0.17.0 of 18 December 2026) | this chapter | when the idea is revisited; our code does not follow upstream changes |
| Charts (Kumoren, CloudNativePG option) | chart version and digest | umbrella chart `Chart.lock` | installer release |

Rules: no `latest` tags; no floating ranges in lock files of a release; an
upgrade of an adopted component is a separate change with its own test run;
a downgrade path exists for every component whose schema it migrates
([chapter 13](13-operations-and-recovery.md)).

## 3.7 Backend measurements (ADR-0018)

Gleam/BEAM OTP is fixed for the hub and Engine: static checks catch type and
exhaustiveness errors before agent-generated code runs. See
[ADR-0018](../adr/0018-hub-and-ui-elixir-liveview.md) and
[ADR-0036](../adr/0036-web-ui-vue-nuxt-pinia.md): the UI is `kumoren-ui`, so
the slice measures the accepted backend only.

The check is a three-day slice. Before it starts, a baseline estimate and a
memory budget are written down. The slice must show:

| Probe | Passes when |
|---|---|
| OIDC | code flow against a real OIDC issuer in the hub (BFF), cookie session, refresh and expiry |
| Pod watch | agent pod state changes reach an SSE topic from the Kubernetes watch |
| Token stream | model tokens arrive on the SSE stream at stream speed, Stop works mid-stream |
| Reconnect | after a stream drop, a client resyncs by cursor and a pending approval is **not** sent twice |
| Log stream | 5,000 log lines stream over the SSE connection without the client falling behind |

UI checks (2,000-line diff view, 500-row virtualised table, rendering of the
log and token streams) are not part of the slice; they are acceptance tests of
`kumoren-ui` ([chapter 17](17-web-ui.md#1711-testing)). Record peak memory per session,
events per second and recovery time. Missed targets require tuning and a repeat measurement,
not another stack selection.

## 3.8 Review §4 wishes: decisions

Each wish of review §4 is either included here or rejected with a reason.

| # | Wish | Decision | Where |
|---|---|---|---|
| 1 | Credit Coder, JupyterHub and the Databricks plane split instead of saying "not needed"; mark mailbox, epoch, turn API, checkpoint as own | included | 3.2 hub rows |
| 2 | Per-library mode for Gleam, OTP, Wisp, Mist, Ecto SQL, Postgrex, Oban, Kubernetes API, oidcc; LibreChat and Dictator as ideas; screens and user schedules own | included | 3.2 hub and UI rows |
| 3 | Hermes idea only; Kumoren Engine, terminal backend and snapshot protocol own | included | 3.2, 3.3.4 |
| 4 | Separate the Hindsight service from our tenant/validator, MemoryPort integration, ACL filter and promotion; adopt+extend only if a patch is needed | included | 3.2, 3.3.5 |
| 5 | Unity Catalog ontology as idea, pin the branch commit and primary documentation, do not run the JVM service | included; commit `b71d00c6` pinned | 3.2, 3.3.5, 3.4 |
| 6 | Nacos AI as idea; version resolution, signing, ETag, profile issue own; Backstage only as integration of an existing catalogue | included; Backstage integration rejected for v1 because the pilot has no catalogue | 3.2, 3.4 |
| 7 | Multica as idea for assignment and interaction, Dictator for call limits; B02 contract own; do not attribute B02 guarantees to Multica | included | 3.2 hub rows |
| 8 | OIDC adopt, Keycloak option; policies, status exchange, offline grant, break-glass own; Cedar after v1 | included | 3.2 identity rows, 3.4 |
| 9 | agentgateway and MCP adopt; Dictator idea for approvals; vault, catalog and decisions own; choose the egress proxy before install | included; Smokescreen proposed, confirmation in chapter 11 | 3.2, 3.3.6 |
| 10 | LiteLLM MIT core adopt; hook, reservation and settlement own; Databricks system tables idea; URL and licence of embedding weights in the manifest | included | 3.2, 3.5 |
| 11 | GitLab Runner idea; Kubernetes Jobs and Podman adopt; Job API, executors, grants, limits own; agent-sandbox option | included; agent-sandbox moved to "later option" because it adds a CRD controller | 3.2, 3.4 |
| 12 | PostgreSQL, pgvector, S3 API, Secrets adopt; CloudNativePG and SeaweedFS options; indexes, restore, KMS adapter own | included | 3.2 data rows |
| 13 | Helm and Compose adopt; chart, preflight, reconcile, migration and Mattermost adapter own | included | 3.2 delivery and channel rows |
| 14 | OpenTelemetry adopt, ClickHouse optional; decision log, cost metrics, eval sets and release criteria own | included; ClickHouse is "later", not a v1 option | 3.2, 3.4 |
| 15 | Extension through public API is not a fork: name version, extension point and update owner for Hindsight and LiteLLM | included; Hermes is not integrated | 3.3.4 table |
| 16 | agentgateway executes, it does not hold a second independent policy | included | 3.3.6 |
| 17 | Per shipped image: digest, licence, composition, how to disable outbound calls | included | 3.5 items 4–5 |
| 18 | Clean build without closed packages; Multica without code or UI resources | included | 3.5 items 2–3, 3.4 |
| 19 | Relabel the `job lease` edge in the architecture diagram as handoff to the built-in executor; show pull only as future | covered outside this chapter | diagrams and [chapter 4](04-planes-and-contracts.md); the provenance table already marks pull runners as later |
| 20 | Clarify the difference between forbidden source secrets and temporary job tokens | covered outside this chapter | specified in [chapter 10](10-models-and-compute.md) and [chapter 5](05-identity-and-security.md) |
| 21 | Transition table with actor for ADR-0017; one matrix of roles, screens, permissions, API and negative tests | split | transitions in [chapter 7](07-team-agents-and-tasks.md); the matrix in [chapter 2](02-roles-and-journeys.md#29-role-screen-permission-matrix) |

## 3.9 Open items

| Item | Owner | Due |
|---|---|---|
| Re-check versions and licences of the UI rows at every lockfile bump | UI maintainers | every UI release |
| Confirm Smokescreen as the egress proxy or replace it | platform team | before the first install (chapter 11) |
| Verify runtime SBOM against the locked Gleam dependency graph; reject embedded foreign runtimes and plugin loaders | platform team | every runtime upgrade |
| The MCP specification is in a licence transition (MIT → Apache-2.0, documentation CC-BY-4.0); re-check before release | integrator | release |
| Per-session memory and stream lag under load | hub maintainers | three-day slice |

## 3.10 Acceptance

1. Every component mentioned as a building block in chapters 1–16 has exactly
   one row in section 3.2 or 3.4; a script comparing component names in the
   chapters with the table finds no missing row.
2. Every row whose mode is not **own** has a URL that resolves (HTTP 200 after
   redirects) at release time; every **own** row links to the spec chapter
   that defines it.
3. Every adopt+extend row names its extension point, and there is a separate
   own row for our extension code.
4. A clean build from the public repository with no private registry access
   produces all images; the licence scan reports only allowed licences.
5. No image contains files from the LiteLLM `enterprise/` directory or from
   Multica; the similarity check on idea-derived modules is clean.
6. The release manifest lists digest, licence, SBOM and outbound-call switch
   for each image, and URL, licence and digest for each model file.
7. Postflight observes no outbound connection outside the egress allow-list
   with telemetry left at defaults.
8. The measurement report compares memory, event throughput and reconnect results to the baseline.

## 3.11 Decision records

Used: [ADR-0006](../adr/0006-mcp-hub.md),
[ADR-0007](../adr/0007-model-gateway.md),
[ADR-0011](../adr/0011-install-helm-without-operator.md),
[ADR-0013](../adr/0013-control-and-compute-planes.md),
[ADR-0014](../adr/0014-agent-runtime-hermes-python.md),
[ADR-0016](../adr/0016-registry-in-hub-postgres.md),
[ADR-0017](../adr/0017-task-workspace.md),
[ADR-0018](../adr/0018-hub-and-ui-elixir-liveview.md) (accepted),
[ADR-0020](../adr/0020-memory-layer.md),
[ADR-0021](../adr/0021-fully-open-source.md),
[ADR-0036](../adr/0036-web-ui-vue-nuxt-pinia.md) (UI; supersedes the UI part of ADR-0018).
Created: [ADR-0035](../adr/0035-provenance-modes.md) — provenance modes
(closes review B15).
