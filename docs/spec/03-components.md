# 3. Components and technologies, provenance map, licences, versions

[HTTP, actor and candidate assessment](gleam-probe.md) and [Oban transaction probe](oban-probe.md)
separate executed checks from candidate evaluation. Evaluate llm_wire and Relay inside
adapters only, not as alternative gateways or already qualified dependencies.

See [§19.1](19-workspace.md#191-product-boundaries-and-provenance) for the four product surfaces.

Purpose. This chapter lists every building block of Kumoren v1 and states
where it comes from: taken as is, taken and extended, taken only as an idea, or
written by us without a reference. It separates the core we adopt from the
adapters we write and from the ideas we borrow, records the source URL and
licence for every referenced component, and defines how versions, images and
licences are pinned and checked. It closes review B15 and answers the
provenance wishes of review §4. The full table in section 3.2 is the source the
specification index links to.

## 3.1 Provenance modes

The modes are defined in [ADR-0035](../adr/0035-provenance-modes.md). The exact
labels are binding; no other label may appear in the table.

| Mode | Meaning | What the row must contain | Who owns updates |
|---|---|---|---|
| **adopt** | Upstream code or a published protocol taken as is, unmodified, version pinned | URL of the upstream, licence, pinned version or commit in the release manifest | we bump the pin; upstream owns the code |
| **adopt+extend** | Upstream modified by a patch proposed upstream; a separate public API plugin keeps upstream adopt | URL, licence, the named extension point, and a row of our own for the extension code | upstream owns the core; we own the extension and re-test it on every bump |
| **idea** | Only the model, vocabulary or design idea is taken; all code is ours; no upstream code, assets or UI resources are copied | URL of the primary source (repository, specification or documentation page), licence or explicit unknown rights without reuse grant, dated edition or revision, what exactly is borrowed | we own the code; the source is credited in this table |
| **own** | Our own design and code with no external reference | "own, specified in this spec"; URL = the spec chapter that defines it | we own it |

Rules:

The edition date for every idea row without a more specific revision is 2026-12-20
(the design baseline, not a claim of live verification). `Docs` means rights unverified,
no copying or redistribution. Record the actual consulted revision before release.

1. A component that is both adopted and extended appears as two rows: the
   upstream (adopt or adopt+extend) and our extension (own). This keeps the
   line between upstream core and our adapter visible, as review §4 asks.
2. Rows with mode **own** link to the spec chapter that defines the
   component; no row has an empty URL. Check external URLs at release; a recorded source is not a live status check.
3. The Licence column names the SPDX identifier where one exists. "Docs" means
   the reference is a document, not permission to distribute code or assets.
   For protocols we implement the interface without redistributing the text.
4. A protocol (OIDC, MCP, S3 API, OTLP) is listed as **adopt**: we implement
   or consume it without changing it.
5. Optional components are marked "option" in the Component column; they are
   never required for a v1 install.

## 3.2 Full provenance table

One row per building block. Use the [G0 crosswalk](#321-g0-crosswalk-at-b15)
to trace owners, chapters and screens to these keys.

| Layer | Component | Mode | Reference | URL | Licence | What we write |
|---|---|---|---|---|---|---|
| Hub H01 | Erlang/OTP runtime | adopt | Erlang/OTP | https://github.com/erlang/otp | Apache-2.0 | nothing; pinned in the release image |
| Hub H02 | Gleam | adopt | Gleam | https://github.com/gleam-lang/gleam | Apache-2.0 | hub, executors and Kumoren Engine on BEAM |
| Hub H03 | glubsub | adopt | glubsub 1.2.0 | https://hexdocs.pm/glubsub/ | Apache-2.0 | local hints only; no distributed Erlang |
| Hub H04 | gleam_stdlib | adopt | gleam_stdlib | https://github.com/gleam-lang/stdlib | Apache-2.0 | typed domain code and Dynamic decoders |
| Hub H05 | gleam_otp | adopt | gleam_otp | https://github.com/gleam-lang/otp | Apache-2.0 | supervision and session actors |
| Hub H06 | Wisp | adopt | Wisp | https://github.com/gleam-wisp/wisp | Apache-2.0 | HTTP handlers and middleware |
| Hub H07 | Mist | adopt | Mist | https://github.com/rawhat/mist | Apache-2.0 | HTTP server and SSE streaming |
| Hub H08 | Elixir | adopt | Elixir | https://github.com/elixir-lang/elixir | Apache-2.0 | thin Oban and database FFI only |
| Hub H09 | Ecto | adopt | Ecto | https://github.com/elixir-ecto/ecto | Apache-2.0 | shared Repo |
| Hub H10 | Ecto SQL | adopt | Ecto SQL | https://github.com/elixir-ecto/ecto_sql | Apache-2.0 | parameterized SQL, migrations and the transaction primitive that H16 uses; H16 owns the transaction boundary |
| Hub H11 | Postgrex | adopt | Postgrex | https://github.com/elixir-ecto/postgrex | Apache-2.0 | PostgreSQL driver behind Ecto SQL |
| Hub H12 | gleam_erlang | adopt | gleam_erlang | https://github.com/gleam-lang/erlang | Apache-2.0 | BEAM interop |
| Hub H13 | gleam_json | adopt | gleam_json | https://github.com/gleam-lang/json | Apache-2.0 | wire formats |
| Hub H14 | gleam_http | adopt | gleam_http | https://github.com/gleam-lang/http | Apache-2.0 | typed requests and responses |
| Hub H15 | Oban (open-source edition only) | adopt | Oban | https://github.com/oban-bg/oban | Apache-2.0 | queues for jobs, schedules, sweepers; no paid Oban Pro features |
| Hub H16 | Oban and database FFI | own | own, specified in this spec | [04-planes-and-contracts.md](04-planes-and-contracts.md) | Apache-2.0 (ours) | typed workers, transaction boundary, domain fences and error mapping |
| Hub H17 | Kubernetes API | adopt | Kubernetes | https://kubernetes.io/docs/reference/kubernetes-api/ | Docs (protocol) | typed HTTP client for namespace-scoped pod create/watch/delete and Job operations |
| Hub H18 | OIDC relying party library | adopt | oidcc | https://github.com/erlef/oidcc | Apache-2.0 | login flow, token validation, discovery checks in preflight |
| Hub H19 | Session actor, mailbox, turn scheduling | own | own, specified in this spec | [04-planes-and-contracts.md](04-planes-and-contracts.md) | Apache-2.0 (ours) | one process per active agent, ordered mailbox, `turns:next` API |
| Hub H20 | Leadership, epoch-checked mutations | own | own, specified in this spec | [04-planes-and-contracts.md](04-planes-and-contracts.md) | Apache-2.0 (ours) | dedicated direct connection for leadership and LISTEN, epoch check before every mutation ([chapter 4](04-planes-and-contracts.md)) |
| Hub H21 | Checkpoints and resume (`pending_approval`, `pending_job`, `pending_call`) | own | own, specified in this spec | [04-planes-and-contracts.md](04-planes-and-contracts.md) | Apache-2.0 (ours) | checkpoint records, resume, job↔checkpoint join ([chapter 10](10-models-and-compute.md)) |
| Hub H22 | Wake, sleep and idle culling of agent pods | idea | JupyterHub spawner and idle culler 6.3.0 | https://github.com/jupyterhub/jupyterhub | BSD-3-Clause | lifecycle state machine and culler in the hub; no JupyterHub code |
| Hub H23 | Pod lifecycle, autostop, templates per team | idea | Coder v2.39.7 | https://github.com/coder/coder | AGPL-3.0 (idea only, no code) | per-team runtime pin and autostop settings; no Coder code or assets |
| Hub H24 | Control plane / compute plane split | idea | Databricks high-level architecture | https://docs.databricks.com/aws/en/getting-started/high-level-architecture | Docs | the two-plane boundary of [ADR-0013](../adr/0013-control-and-compute-planes.md) |
| Hub H25 | `Authorizer`, RBAC tables, grants | own | own, specified in this spec | [05-identity-and-security.md](05-identity-and-security.md) | Apache-2.0 (ours) | `check(principal, action, resource, context)`, roles, offline grants, break-glass |
| Hub H26 | Turn token minting (JWT 1–5 min) | own | own, specified in this spec | [04-planes-and-contracts.md](04-planes-and-contracts.md) | Apache-2.0 (ours) | claims, signing keys, rotation, per-hop narrowing |
| Hub H27 | Registry of skills, MCP servers, profiles | idea | Nacos AI resource model 3.3.1 | https://github.com/alibaba/nacos/blob/develop/specs/en/ai/ai-resource-model-spec.md | Apache-2.0 | immutable versions, labels, ETag, digest pinning, profile resolution ([ADR-0016](../adr/0016-registry-in-hub-postgres.md)) |
| Hub H28 | Team board assignment pattern | idea | Multica v0.17.0 — agents as assignees | https://github.com/multica-ai/multica | Multica License (Apache-2.0 + additional conditions; idea only) | tasks, runs, reviews, acceptance by a human ([ADR-0017](../adr/0017-task-workspace.md)) |
| Hub H29 | Agent interaction pattern | idea | Multica v0.17.0 | https://multica.ai/docs/agents | Docs | mediated interaction only; H41 owns B02, U19 credits the call limit idea |
| Hub H30 | Approval card and approval scopes | own | own, specified in this spec | [04-planes-and-contracts.md](04-planes-and-contracts.md) | Apache-2.0 (ours) | one card for web and Mattermost, `once` or bounded `session`; `always` managed separately ([chapter 5](05-identity-and-security.md)) |
| Hub H31 | Usage dimensions | idea | Databricks system tables | https://docs.databricks.com/aws/en/admin/system-tables/ | Docs | usage rows by person, team, model and request ID; not the reservation algorithm |
| Hub H32 | Audit table and stream | own | own, specified in this spec | [04-planes-and-contracts.md](04-planes-and-contracts.md) | Apache-2.0 (ours) | decisions, chain ids, masked fields, retention setting |
| Hub H33 | Executor interface, `kubernetes` and `local` executors | own | own, specified in this spec | [04-planes-and-contracts.md](04-planes-and-contracts.md) | Apache-2.0 (ours) | modules of the hub release that run `kumoren.dev/job/v1` |
| Hub H34 | Pull runner protocol (later, out of v1) | idea | GitLab Runner | https://docs.gitlab.com/runner/ | Docs | nothing in v1; the job spec stays runner-neutral |
| Hub H35 | Runtime API and operation ledger | own | own, specified in this spec | [04-planes-and-contracts.md](04-planes-and-contracts.md) | Apache-2.0 (ours) | versioned events, operation keys, outbox, reconciliation and receipts |
| Hub H36 | Agent lifecycle and rollout | own | own, specified in this spec | [06-hermes-lifecycle.md](06-hermes-lifecycle.md) | Apache-2.0 (ours) | wake, cull, sleep, templates and runtime pins |
| Hub H37 | Schedules | own | own, specified in this spec | [19-workspace.md](19-workspace.md) | Apache-2.0 (ours) | trigger definitions and occurrences; direct runs and Planner card creation are distinct targets, one scheduler |
| Hub H38 | Agent Planner | own | own, specified in this spec | [19-workspace.md](19-workspace.md) | Apache-2.0 (ours) | private cards per agent, dependencies, priority, admission counters and deferred starts |
| Hub H39 | Team board | own | own, specified in this spec | [07-team-agents-and-tasks.md](07-team-agents-and-tasks.md) | Apache-2.0 (ours) | agent assignments, clarification threads, result returns, runs, review, tasks MCP server and authorized publication; no Planner mirror |
| Hub H40 | Kumoren Workspace | own | own, specified in this spec | [19-workspace.md](19-workspace.md) | Apache-2.0 (ours) | projects, session references, attention, interventions, handoff receipts and experiment history; no implicit file or memory sharing |
| Hub H41 | Delegation | own | own, specified in this spec | [07-team-agents-and-tasks.md](07-team-agents-and-tasks.md) | Apache-2.0 (ours) | B02 rights intersection, depth, payer and chain audit |
| Hub H42 | Registry and skill bundles | own | own, specified in this spec | [09-registry-skills-mcp.md](09-registry-skills-mcp.md) | Apache-2.0 (ours) | resolution, labels, signing and verification, import/export, evaluation and canary guard |
| Hub H43 | Models and quota ledger | own | own, specified in this spec | [10-models-and-compute.md](10-models-and-compute.md) | Apache-2.0 (ours) | endpoint registry, capability and price checks, reservation, settlement, usage and route receipts |
| Hub H44 | Compute job state | own | own, specified in this spec | [10-models-and-compute.md](10-models-and-compute.md) | Apache-2.0 (ours) | dispatch, checkpoint join, output manifests and reconciliation |
| UI U01 | TypeScript | adopt | TypeScript | https://github.com/microsoft/TypeScript | Apache-2.0 | all `kumoren-ui` code, strict mode ([chapter 17](17-web-ui.md)) |
| UI U02 | Vue 3 | adopt | Vue | https://github.com/vuejs/core | MIT | component model and reactivity of `kumoren-ui` |
| UI U03 | Nuxt (SPA mode, `ssr: false`) | adopt | Nuxt | https://github.com/nuxt/nuxt | MIT | routing, build and modules; output is a static bundle served by the hub |
| UI U04 | Pinia | adopt | Pinia | https://github.com/vuejs/pinia | MIT | view and cache state only; the hub is the source of truth |
| UI U05 | Nuxt UI | adopt | Nuxt UI | https://github.com/nuxt/ui | MIT | layout, forms, tables, modals, chat components |
| UI U06 | Reka UI (under Nuxt UI) | adopt | Reka UI | https://github.com/unovue/reka-ui | MIT | accessible primitives |
| UI U07 | TanStack Virtual | adopt | TanStack Virtual | https://github.com/TanStack/virtual | MIT | virtualised log view and 500-row tables |
| UI U08 | Server-Sent Events | adopt | SSE | https://html.spec.whatwg.org/multipage/server-sent-events.html | Web standard | Fetch stream, per-topic cursors, presence, backoff |
| UI U09 | openapi-typescript and openapi-fetch | adopt | openapi-typescript | https://github.com/openapi-ts/openapi-typescript | MIT | types and typed client generated from the hub OpenAPI document |
| UI U10 | CodeMirror 6 merge view | adopt | CodeMirror | https://code.haverbeke.berlin/codemirror/merge | MIT | diff views and the knowledge draft editor |
| UI U11 | markdown-it | adopt | markdown-it | https://github.com/markdown-it/markdown-it | MIT | Markdown rendering, raw HTML disabled |
| UI U12 | DOMPurify | adopt | DOMPurify | https://github.com/cure53/DOMPurify | MPL-2.0 or Apache-2.0 (Apache-2.0 chosen) | sanitising every HTML string |
| UI U13 | `@nuxtjs/i18n` | adopt | Nuxt i18n | https://github.com/nuxt-modules/i18n | MIT | message catalogues |
| UI U14 | Vitest | adopt | Vitest | https://github.com/vitest-dev/vitest | MIT | unit tests |
| UI U15 | Playwright | adopt | Playwright | https://github.com/microsoft/playwright | Apache-2.0 | end-to-end tests |
| UI U16 | oasdiff (CI) | adopt | oasdiff | https://github.com/oasdiff/oasdiff | Apache-2.0 | breaking-change check alongside our HTTP conformance tests against canonical YAML |
| UI U17 | Screens, stores, event client, log view, approval card, Markdown pipeline configuration, user schedules | own | own, specified in this spec | [17-web-ui.md](17-web-ui.md) | Apache-2.0 (ours) | all screens in [chapter 17](17-web-ui.md), including the [Workspace surfaces](19-workspace.md) |
| UI U18 | Chat interaction patterns (streaming, tool blocks, stop) | idea | LibreChat | https://github.com/LibreChat-AI/LibreChat | MIT | layout and interaction ideas; no LibreChat code |
| UI U19 | Confirmation and call-limit patterns | idea | Dictator architecture | https://github.com/TelegramMessenger/Dictator/blob/main/docs/architecture.md | MIT | approval prompts, mediated calls, limits and idle-only restarts; no code |
| UI U20 | Workspace, Planner and Schedules views | own | own, specified in this spec | [19-workspace.md](19-workspace.md) | Apache-2.0 (ours) | project switching, selection, inert inspection and explicit handoff in `kumoren-ui`, not a second client |
| UI U21 | Workspace session UX | idea | Orca v1.4.315 | https://github.com/stablyai/orca | MIT | [parallel sessions](https://orca.dev/), switching, inspecting changes and steering only; not Team board, code or assets |
| UI U22 | Nuxt test utils | adopt | Nuxt test utils | https://github.com/nuxt/test-utils | MIT | component tests |
| UI U23 | axe-core | adopt | axe-core | https://github.com/dequelabs/axe-core | MPL-2.0 | test only, not shipped |
| UI U24 | WCAG 2.2 | adopt | W3C | https://www.w3.org/TR/WCAG22/ | W3C document licence | AA acceptance target |
| Data D01 | PostgreSQL 16+ | adopt | PostgreSQL | https://www.postgresql.org/docs/ | PostgreSQL | schemas `hub` and `oban` in one database, Hindsight in its own database ([chapter 13](13-operations-and-recovery.md)) |
| Data D02 | pgvector | adopt | pgvector | https://github.com/pgvector/pgvector | PostgreSQL | nothing; used by Hindsight and the knowledge search |
| Data D03 | CloudNativePG (option, bundled database) | adopt | CloudNativePG | https://github.com/cloudnative-pg/cloudnative-pg | Apache-2.0 | `Cluster` manifests in the chart; operator and CRDs installed beforehand by a cluster-admin step |
| Data D04 | S3 API (object store protocol) | adopt | Amazon S3 API | https://docs.aws.amazon.com/AmazonS3/latest/API/Welcome.html | Docs (protocol) | snapshot, artifact, log and backup layout; hub only; require version operations and probes in chapter 12 |
| Data D05 | SeaweedFS (option, bundled object store for pilots and single node) | adopt | SeaweedFS | https://github.com/seaweedfs/seaweedfs | Apache-2.0 | chart values; production uses the customer's S3 |
| Data D06 | Kubernetes Secrets | adopt | Kubernetes Secrets | https://kubernetes.io/docs/concepts/configuration/secret/ | Apache-2.0 | master key reference, IdP client secret, database credentials |
| Data D07 | External Secrets Operator (option) | adopt | External Secrets | https://github.com/external-secrets/external-secrets | Apache-2.0 | documented values only; Kumoren does not require it |
| Data D08 | KMS adapter and key wrapping | own | own, specified in this spec | [05-identity-and-security.md](05-identity-and-security.md) | Apache-2.0 (ours) | wrap/unwrap of the master key; file key in single-node mode |
| Agent runtime R01 | Hermes Agent | idea | Hermes Agent (historical source `1a58f091`) | https://github.com/NousResearch/hermes-agent | MIT | historical functional reference only; no dependency ([ADR-0014](../adr/0014-agent-runtime-hermes-python.md)) |
| Agent runtime R02 | Minimal reasoning loop | idea | FreeHand | https://github.com/microsoft/FreeHand/blob/deb58939a78916349ffe50c50deeae555c7e770f/src/freehand/runtime/agent.py#L1869-L2000 | MIT (no code shipped) | model-directed context and action selection, not an extension API |
| Agent runtime R03 | SQLite | adopt | SQLite | https://sqlite.org/copyright.html | Public domain (not an SPDX licence; distribution blocked pending ADR) | disposable local cache only; never hub or recovery state |
| Agent runtime R04 | Kumoren Engine (`kumoren-runtime`) | own | own, specified in this spec | [06-hermes-lifecycle.md](06-hermes-lifecycle.md) | Apache-2.0 (ours) | Gleam/OTP turn loop, gateway clients, checkpoint protocol and `compute` tools |
| Agent runtime R05 | Terminal backend and `terminal` container | own | own, specified in this spec | [06-hermes-lifecycle.md](06-hermes-lifecycle.md) | Apache-2.0 (ours) | team shell disabled; `kumoren-exec` file boundary, no turn token, no listening sockets; the pod's shared network namespace is not the boundary ([chapter 6](06-hermes-lifecycle.md)) |
| Agent runtime R06 | Snapshot and restore protocol | own | own, specified in this spec | [13-operations-and-recovery.md](13-operations-and-recovery.md) | Apache-2.0 (ours) | two archives `home` and `work`, one manifest with generation, pointer after both digests; hub signs filtered restore views |
| Agent runtime R07 | Engine memory client | own | own, specified in this spec | [06-hermes-lifecycle.md](06-hermes-lifecycle.md) | Apache-2.0 (ours) | explicit typed calls to the hub memory API |
| Agent runtime R08 | zstd | adopt | Zstandard | https://github.com/facebook/zstd | BSD-3-Clause selected | archive compression |
| Memory M01 | Hindsight memory service | adopt | Hindsight | https://github.com/vectorize-io/hindsight | MIT | nothing in Hindsight; runs behind the hub ([ADR-0020](../adr/0020-memory-layer.md)) |
| Memory M02 | Hindsight tenant and operation validator extensions | own | own, specified in this spec | [08-memory-and-knowledge.md](08-memory-and-knowledge.md) | Apache-2.0 (ours) | `TenantExtension` (hub-signed requests only), `OperationValidatorExtension` (banks, tags, operations from claims) |
| Memory M03 | MemoryPort, adapters, Hub memory API, ACL filter, proposals, steward flow | own | own, specified in this spec | [08-memory-and-knowledge.md](08-memory-and-knowledge.md) | Apache-2.0 (ours) | `prefetch`, `retain`, `propose`, `forget`, `export`; provenance and ACL intersection ([chapter 8](08-memory-and-knowledge.md)) |
| Memory M04 | Embedding model `multilingual-e5-small` | adopt | intfloat/multilingual-e5-small | https://huggingface.co/intfloat/multilingual-e5-small | MIT | nothing; weights digest and licence recorded in the release manifest |
| Memory M05 | Reranker FlashRank | adopt | FlashRank | https://github.com/PrithivirajDamodaran/FlashRank | Apache-2.0 | nothing; model file digest in the manifest |
| Knowledge K01 | Ontology of knowledge pages (pages, snippets, owners, domains) | idea | Unity Catalog ontology branch, pinned commit `b71d00c6` | https://github.com/unitycatalog/unitycatalog/tree/ontology | Apache-2.0 | hub tables for domains, pages, snippets; no JVM service is run |
| Knowledge K02 | Platform knowledge, governed pages, Git history, API and MCP | own | own, specified in this spec | [08-memory-and-knowledge.md](08-memory-and-knowledge.md) | Apache-2.0 (ours) | publish/draft flow, git commits of published versions, search tool |
| Knowledge K03 | Connectors (Markdown, git) | own | own, specified in this spec | [08-memory-and-knowledge.md](08-memory-and-knowledge.md) | Apache-2.0 (ours) | sync into `o:` banks with source ACL tags; fail-safe on mass removal |
| Knowledge K04 | Git | adopt | Git | https://github.com/git/git | GPL-2.0-only (distribution blocked pending ADR) | published page history and recovery bundles |
| Knowledge K05 | Domain ontology | idea | Databricks Unity Ontology | https://docs.databricks.com/aws/en/unity-ontology/ | 2026-12-20 consulted edition; rights unverified; no redistribution | typed objects, actions and dependencies |
| Knowledge K06 | Incremental wiki | idea | Andrej Karpathy LLM Wiki | https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f | 2026-12-20 consulted edition; rights unverified; no redistribution | incremental linked drafts and citation lint |
| Knowledge K07 | Hybrid knowledge lookup | idea | Garry Tan GBrain | https://github.com/garrytan/gbrain | 2026-12-20 consulted edition; rights unverified; no redistribution | hybrid retrieval and temporal evidence |
| Gateways G01 | LiteLLM proxy (MIT core only) | adopt | LiteLLM, isolated transport | https://github.com/BerriAI/litellm | MIT (core); `enterprise/` directory excluded from the build | routes to registered model endpoints; no enterprise code is built or shipped |
| Gateways G02 | Kumoren Gleam policy proxy | own | own, specified in this spec | [10-models-and-compute.md](10-models-and-compute.md) | Apache-2.0 (ours) | turn token check, model policy, reservation before request, settlement after, actual route to audit |
| Gateways G03 | agentgateway (MCP gateway) | adopt | agentgateway | https://github.com/agentgateway/agentgateway | Apache-2.0 | configuration only: JWT validation, routing, enforcement of claims; no second policy |
| Gateways G04 | Model Context Protocol | adopt | MCP specification | https://modelcontextprotocol.io/ | Apache-2.0 (new contributions; older parts MIT) | MCP servers and the catalog speak it unchanged |
| Gateways G05 | MCP hub: vault, catalog, `search → describe → call`, output truncation | own | own, specified in this spec | [09-registry-skills-mcp.md](09-registry-skills-mcp.md) | Apache-2.0 (ours) | ExtMcp callout, per-call credential injection, vault, catalog of tools and profiles per agent |
| Gateways G06 | Egress proxy (Smokescreen) | adopt | Smokescreen | https://github.com/stripe/smokescreen | MIT | allow-list by domain name per agent profile and job; final choice confirmed in [chapter 11](11-company-infrastructure.md) |
| Gateways G07 | DSSE | adopt | DSSE | https://github.com/secure-systems-lab/dsse | Docs (specification only; no implementation rights assumed) | signature envelope, not a signing service |
| Gateways G08 | OCI distribution | adopt | OCI Distribution Spec | https://github.com/opencontainers/distribution-spec | Apache-2.0 | optional skill bundle transport |
| Gateways G09 | Chat completions wire format | adopt | OpenAI API | https://platform.openai.com/docs/api-reference/chat | Docs (API) | compatible endpoints; no required vendor |
| Identity I01 | OpenID Connect Core 1.0 | adopt | OpenID Foundation | https://openid.net/specs/openid-connect-core-1_0.html | Docs (specification) | nothing; the company IdP is the default issuer |
| Identity I02 | Keycloak (option, bundled IdP) | adopt | Keycloak | https://github.com/keycloak/keycloak | Apache-2.0 | realm import with groups claim; only where the company has no OIDC IdP |
| Identity I03 | `IdpStatus` adapter and background start check | own | own, specified in this spec | [05-identity-and-security.md](05-identity-and-security.md) | Apache-2.0 (ours) | status and groups query before every background start, retry and continuation |
| Identity I04 | Offline grants, break-glass, service agent ownership | own | own, specified in this spec | [05-identity-and-security.md](05-identity-and-security.md) | Apache-2.0 (ours) | grant records, revocation, owner reassignment ([chapter 5](05-identity-and-security.md)) |
| Identity I05 | JWT | adopt | RFC 7519 | https://www.rfc-editor.org/rfc/rfc7519 | IETF Trust (specification) | token format |
| Identity I06 | JOSE | adopt | Erlang JOSE | https://github.com/potatosalad/erlang-jose | MIT | sign and verify tokens |
| Identity I07 | OTP crypto | adopt | Erlang/OTP crypto | https://www.erlang.org/doc/apps/crypto/crypto.html | Apache-2.0 | vault primitives and registry signature verification |
| Identity I08 | OAuth authorization code with PKCE | adopt | OAuth 2.1 draft | https://datatracker.ietf.org/doc/html/draft-ietf-oauth-v2-1 | IETF Trust (specification) | MCP user connections; pin draft revision |
| Compute C01 | Kubernetes (pods, Jobs, NetworkPolicy, RuntimeClass) | adopt | Kubernetes | https://github.com/kubernetes/kubernetes | Apache-2.0 | manifests created by the hub; no operator and no CRDs of our own ([ADR-0011](../adr/0011-install-helm-without-operator.md)) |
| Compute C02 | Kubernetes Jobs as job backend | adopt | Kubernetes Job | https://kubernetes.io/docs/concepts/workloads/controllers/job/ | Apache-2.0 | job pod template with limits, deadline, artifacts upload |
| Compute C03 | Job spec `kumoren.dev/job/v1` | own | own, specified in this spec | [10-models-and-compute.md](10-models-and-compute.md) | Apache-2.0 (ours) | schema, validation, events, operation key ([chapter 10](10-models-and-compute.md)) |
| Compute C04 | Podman (rootless, single-node `local` executor) | adopt | Podman | https://github.com/podman-container-tools/podman | Apache-2.0 | calls of the `local` executor |
| Compute C05 | gVisor (option, `runtimeClassName`) | adopt | gVisor | https://github.com/gvisor/gvisor | Apache-2.0 | nothing; RuntimeClass name passed in values and checked by a probe pod |
| Compute C06 | Kata Containers (option, `runtimeClassName`) | adopt | Kata Containers | https://github.com/kata-containers/kata-containers | Apache-2.0 | nothing; same as gVisor |
| Delivery L01 | Helm | adopt | Helm | https://github.com/helm/helm | Apache-2.0 | nothing in Helm |
| Delivery L02 | Kumoren umbrella chart | own | own, specified in this spec | [12-installation.md](12-installation.md) | Apache-2.0 (ours) | chart, values schema, hooks for preflight and postflight |
| Delivery L03 | Docker Compose (single-node mode) | adopt | Docker Compose | https://github.com/docker/compose | Apache-2.0 | `compose.yaml` for single node |
| Delivery L04 | Installer CLI, preflight, postflight, reconcile | own | own, specified in this spec | [12-installation.md](12-installation.md) | Apache-2.0 (ours) | one scenario shared by CLI and Helm ([chapter 12](12-installation.md)) |
| Delivery L05 | OCI image layout | adopt | OCI Image Spec | https://github.com/opencontainers/image-spec | Apache-2.0 | offline bundle only when claimed |
| Channels T01 | Mattermost REST and WebSocket API | adopt | Mattermost API | https://developers.mattermost.com/api-documentation/ | Docs (API); the server itself is run by the customer | nothing; the server is not shipped by Kumoren |
| Channels T02 | Mattermost channel adapter | own | own, specified in this spec | [07-team-agents-and-tasks.md](07-team-agents-and-tasks.md) | Apache-2.0 (ours) | threads, approval card, OAuth account link, event dedup |
| Channels T03 | Interactive messages | adopt | Mattermost | https://developers.mattermost.com/integrate/plugins/interactive-messages/ | Docs (API) | approval buttons |
| Channels T04 | Company Mattermost endpoint | adopt | Mattermost | https://github.com/mattermost/mattermost | API only; server under separate edition terms (not shipped) | pilot connects to a customer-operated server, not an adoption of its code |
| Observability O01 | OpenTelemetry (OTLP, Erlang SDK) | adopt | OpenTelemetry | https://github.com/open-telemetry/opentelemetry-erlang | Apache-2.0 | spans and metrics in hub and runtime; export to the customer's backend |
| Observability O02 | Prometheus metrics format | adopt | Prometheus | https://github.com/prometheus/prometheus | Apache-2.0 | `/metrics` endpoints of hub and gateways; no bundled Prometheus server |
| Observability O03 | ClickHouse (later, option) | adopt | ClickHouse | https://github.com/ClickHouse/ClickHouse | Apache-2.0 | nothing in v1; OTLP export is enough |
| Observability O04 | Eval harness, regression gate, release criteria | own | own, specified in this spec | [14-performance-and-quality.md](14-performance-and-quality.md) | Apache-2.0 (ours) | eval sets for skills and runtime upgrades ([chapter 14](14-performance-and-quality.md)) |
| Operations X01 | Infrastructure contract | own | own, specified in this spec | [11-company-infrastructure.md](11-company-infrastructure.md) | Apache-2.0 (ours) | CA injection, generated network rules, ports, permissions and RACI |
| Operations X02 | Recovery and drills | own | own, specified in this spec | [13-operations-and-recovery.md](13-operations-and-recovery.md) | Apache-2.0 (ours) | backup manifest, independent deny journal and protected head contract, replay quarantine, restore runner and outbound record mode |
| Operations X03 | Capacity and alerts | own | own, specified in this spec | [14-performance-and-quality.md](14-performance-and-quality.md) | Apache-2.0 (ours) | sizing, SLOs and alert rules |
| Operations X04 | Migration and old-hub export adapter | own | own, specified in this spec | [15-pilot-and-rollout.md](15-pilot-and-rollout.md) | Apache-2.0 (ours) | read-only inventory, import, delta, cutover, reconciliation and rollback |
| Operations X05 | Barman | adopt | Barman | https://github.com/EnterpriseDB/barman | GPL-3.0 family (verify exact grant; no distribution without ADR) | WAL and base backups for bundled database; see §3.5 |
| Release Q01 | Release pipeline and acceptance runner | own | own, specified in this spec | [16-acceptance-and-release.md](16-acceptance-and-release.md) | Apache-2.0 (ours) | profile evidence, attestations and gate reports |
| Release Q02 | Compatibility matrix and contract harness | own | own, specified in this spec | [18-repositories.md](18-repositories.md) | Apache-2.0 (ours) | version mappings, release train and N/N−1 tests |
| Release Q03 | cosign | adopt | cosign | https://github.com/sigstore/cosign | Apache-2.0 | key-based signing; optional for skill publishers; not shipped |
| Release Q04 | Locust | adopt | Locust | https://github.com/locustio/locust | MIT | load driver; not shipped |
| Release Q05 | Toxiproxy | adopt | Toxiproxy | https://github.com/Shopify/toxiproxy | MIT | network faults; not shipped |
| Release Q06 | kind | adopt | kind | https://github.com/kubernetes-sigs/kind | Apache-2.0 | clean test clusters; not shipped |
| Release Q07 | Syft | adopt | Syft | https://github.com/anchore/syft | Apache-2.0 | SBOM generation; not shipped |
| Release Q08 | Grype | adopt | Grype | https://github.com/anchore/grype | Apache-2.0 | vulnerability scan; not shipped |
| Design A01 | Idempotency header | idea | IETF draft | https://datatracker.ietf.org/doc/draft-ietf-httpapi-idempotency-key-header/ | IETF Trust (draft) | request identity, not an external guarantee |
| Design A02 | Status checks | idea | RFC 7662 | https://www.rfc-editor.org/rfc/rfc7662 | IETF Trust (specification) | active principal check |
| Design A03 | Provisioning (later) | idea | RFC 7644 | https://www.rfc-editor.org/rfc/rfc7644 | IETF Trust (specification) | SCIM, not implemented in v1 |
| Design A04 | Approval scopes | idea | Claude Code | https://docs.anthropic.com/en/docs/claude-code/iam | Docs | permission modes, not decision semantics |
| Design A05 | Vault comparison | idea | Cloak | https://github.com/danielberkompas/cloak | MIT | envelope pattern only |
| Design A06 | MCP record exchange | idea | MCP Registry v1.8.41 | https://github.com/modelcontextprotocol/registry | Apache-2.0 / MIT during relicensing | server.json shape only |
| Design A07 | Pool tags | idea | Databricks compute policies | https://docs.databricks.com/aws/en/admin/clusters/policies | Docs | required cost tags |
| Design A08 | Attestation structure | idea | SLSA v1.0 | https://slsa.dev/spec/v1.0/provenance | Community Specification License 1.0 | build provenance fields |
| Design A09 | Licence layout | idea | REUSE | https://reuse.software/spec/ | CC-BY-SA-4.0 (docs) | headers and licence files |
| Design A10 | Product packaging | idea | GitLab Omnibus | https://gitlab.com/gitlab-org/omnibus-gitlab | MIT (core only) | separate packaging cadence |
| Design A11 | Chart split | idea | GitLab charts | https://gitlab.com/gitlab-org/charts/gitlab | MIT (core only) | separate chart versions |
| Design A12 | Release mapping | idea | GitLab | https://docs.gitlab.com/charts/installation/version_mappings/ | Docs | distribution to component version map |
| Design A13 | Extension repositories | idea | Backstage community plugins | https://github.com/backstage/community-plugins | Apache-2.0 | compatibility declarations |
| Design A14 | Contract publication | idea | Kubernetes staging | https://github.com/kubernetes/kubernetes/tree/master/staging | Apache-2.0 | single contract source |
| Design A15 | Version skew | idea | Kubernetes | https://kubernetes.io/releases/version-skew-policy/ | Docs | explicit compatibility window |
| Design A16 | Monorepo comparison | idea | Grafana | https://github.com/grafana/grafana | AGPL-3.0 (idea only) | when to merge back |
| Design A17 | Chart cadence | idea | argo-helm | https://github.com/argoproj/argo-helm | Apache-2.0 | independent chart releases |
| Design A18 | Specialist continuity | idea | Author’s notes 192 | https://t.me/robofuture/192 | No reuse grant assumed | specialist versus project; no text copied |
| Design A19 | Parallel work | idea | Workflow demonstration | https://youtu.be/Cr7MtQMvYZY | No reuse grant assumed | steering several sessions |
| Design A20 | Experiment history | idea | Author’s notes 184 | https://t.me/robofuture/184 | No reuse grant assumed | learning from reviewed outcomes |
| Design A21 | Specialist roles | idea | Crew template | https://github.com/Rai220/crew_template | No reuse grant assumed | role separation, no templates copied |
| Design A22 | Scenario grouping | idea | Vertical slices | https://www.jimmybogard.com/vertical-slice-architecture/ | Docs | group a change around one use case |
| Design A23 | Adapter boundaries | idea | Hexagonal architecture | https://alistair.cockburn.us/hexagonal-architecture/ | Docs | replace dependencies through ports |

### 3.2.1 G0 crosswalk (AT-B15)

The key in **Layer** identifies one row, not a repository or a version. Ranges
include both ends. Read each line as a set of required bindings, not alternatives.
The first table indexes the defining chapters and their declared building blocks;
repeated mentions need no duplicate rows. Rejected products go in §3.4, not in a
release manifest. Bindings document provenance, not installation. Cedar and O03 in §1 are later options: reject either in a v1 bill of materials. Design sources A22–A23
apply to the module boundaries in §18 via [ADR-0038](../adr/0038-module-contracts.md).

| Chapter | Required inventory keys |
|---|---|
| [01 Scope and deployment](01-scope.md) | H01–H02 H05–H07 H10 H11 H15 H24 H25 H27 H28 H33 H37 H38 H39 H40 R01 R04 U01 U02 U03 U04 U05 U21 M01 K01 G01 G02 G03 I02 T01 O03 |
| [02 Roles and journeys](02-roles-and-journeys.md) | H25 H30 I04 T01 T02 U02 U03 U04 U05 U17 U24 I01 R01 |
| [03 Component and licence policy](03-components.md) | H01–H18 H24 U01–U24 D01–D08 R01–R08 M01–M05 G01–G09 Q01 |
| [04 Planes and contracts](04-planes-and-contracts.md) | H01–H17 H19–H21 H24 H25 H26 H30 H32 H33 H35 I05 U08 U19 D01 R01 R04 R05 R06 G01 G02 G03 T01 C01 C02 A01 |
| [05 Identity and security](05-identity-and-security.md) | H18 H25 H26 H30 I01–I07 D08 T03 G01 G02 G03 G05 A02–A05 |
| [06 Engine lifecycle](06-hermes-lifecycle.md) | H05 H17 H22 H23 H36 D04 R01–R08 C01 U19 |
| [07 Team agents and tasks](07-team-agents-and-tasks.md) | H15 H28 H29 H39 H41 R01 R04 T01–T03 U02–U05 U19 |
| [08 Memory and knowledge](08-memory-and-knowledge.md) | D01 D02 R01 R07 M01–M05 K01–K07 |
| [09 Registry, skills and MCP](09-registry-skills-mcp.md) | H27 H42 G03 G04 G05 G07 G08 I07 I08 Q03 R01 A06 |
| [10 Models and compute](10-models-and-compute.md) | H15 H21 H31 H33 H34 H43 H44 G01 G02 G09 D04 C01–C06 A07 |
| [11 Company infrastructure](11-company-infrastructure.md) | C01 D01 D02 D04 D06 D07 D08 G06 I01 X01 |
| [12 Installation](12-installation.md) | H11 H18 D03 D05 I01 I02 I03 C01 L01–L05 X01 |
| [13 Operations and recovery](13-operations-and-recovery.md) | D01 D03 D04 D08 H15 K04 L01 M01 R06 X02 X05 A05 |
| [14 Performance and quality](14-performance-and-quality.md) | O01 O02 O04 Q04–Q06 X03 |
| [15 Pilot and rollout](15-pilot-and-rollout.md) | T01 T02 T04 X04 |
| [16 Acceptance and release](16-acceptance-and-release.md) | O04 Q01 Q03 Q06–Q08 A08 A09 |
| [17 Web UI](17-web-ui.md) | U01–U24 H30 H37–H40 |
| [18 Repositories and contracts](18-repositories.md) | H02 H05 H06 H07 H10 H15 U02–U05 U09 U16 G01 G02 G03 R01 L01 L03 Q02 Q03 A10–A17 A22 A23 |
| [19 Workspace](19-workspace.md) | H19 H37–H40 U17 U20 U21 R06 A18–A21 |

Split the paired ADR rows before checking ownership. Each owner must resolve to
**own** code. In particular H16 owns the queue boundary over H15 and the
Elixir-bridge transaction boundary over H10 (H10 supplies the connection,
`Repo.transaction` and migration primitive, never a second owner); H16 does not
own schedules or Planner admission. M03 calls M01 through M02, not a second memory
engine. G01's public hooks bind to G02. The per-call extension described in §5
is the Hub's G05 behind G03's configured external authorization, not patched
agentgateway code (§9).

| ADR-0038 owner | Own implementation |
|---|---|
| Identity and policy | H25 H26 H30 I03 I04 |
| Sessions | H19 H20 H21 H35 |
| Schedules | H37 |
| Planner | H38 |
| Team board | H39 |
| Workspace | H40 |
| Memory | M03 |
| Models | H43 G02 |
| Compute | H44 H33 C03 |
| Audit | H32 |
| work infrastructure | H16 |

All views use the same §17 UI stack. The screen index identifies the implementation,
primary domain and any specific borrowed interaction, not a read grant. Screen 12
edits an agent schedule and grant; 23 lists accessible schedules. Screen 22 is not
09. Screen 24 links sessions, not R06 archives. Neither a project link nor a
preview enables team shell.

| Screen | Required inventory keys |
|---|---|
| [01-login](mockups/01-login.html) | U17 H25 I01 H18 |
| [02-home](mockups/02-home.html) | U17 H19 H25 |
| [03-chat](mockups/03-chat.html) | U17 H19 R04 U18 |
| [04-model-select](mockups/04-model-select.html) | U17 H43 G02 |
| [05-approval](mockups/05-approval.html) | U17 H30 U19 |
| [06-agents](mockups/06-agents.html) | U17 H36 |
| [07-team](mockups/07-team.html) | U17 H25 |
| [08-delegation](mockups/08-delegation.html) | U17 H41 H29 U19 |
| [09-board](mockups/09-board.html) | U17 H39 H28 |
| [10-task](mockups/10-task.html) | U17 H39 H28 |
| [11-job](mockups/11-job.html) | U17 H44 C03 |
| [12-schedules](mockups/12-schedules.html) | U17 H37 I04 |
| [13-memory](mockups/13-memory.html) | U17 M03 |
| [14-steward](mockups/14-steward.html) | U17 M03 |
| [15-knowledge](mockups/15-knowledge.html) | U17 K02 K01 K05–K07 |
| [16-skills](mockups/16-skills.html) | U17 H42 H27 |
| [17-mcp](mockups/17-mcp.html) | U17 G05 |
| [18-quotas](mockups/18-quotas.html) | U17 H43 H31 |
| [19-audit](mockups/19-audit.html) | U17 H32 |
| [20-admin-install](mockups/20-admin-install.html) | U17 L04 |
| [21-runtime-rollout](mockups/21-runtime-rollout.html) | U17 H36 |
| [22-planner](mockups/22-planner.html) | U17 H38 U20 |
| [23-schedules](mockups/23-schedules.html) | U17 H37 U20 |
| [24-workspace](mockups/24-workspace.html) | U17 H40 U20 U21 |

**Completeness test.** Enumerate chapter files and declarations, ADR owners, the
four §19.1 surfaces and the §17 screen list against paired HTML/PNG stems **before**
reading this index. Resolve documentation aliases to the same upstream (for example
HexDocs and the package repository). Compare required edges, not just sets of
keys: a missing chapter, owner, screen, component, credit or individual edge fails
G0 even if another line uses that key. Reject duplicate keys, orphan rows, missing
fields, a substituted mode, licence or source, and extensions without an owner.
For each idea compare URL, licence and scope with [credits](../references.md).
These negative controls are the AT-B15 deletion controls: remove H38, unlink U21
from screen 24, or replace the Multica terms with plain Apache-2.0; each must fail
independently and the check names the missing edge. Adding a surface requires its
source declaration and bindings in the same change. This is text acceptance only.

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
| LiteLLM | release tag and image digest; build from MIT core only | private OpenAI-compatible transport API | Kumoren Gleam policy proxy | platform team; quota tests before rollout |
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

LiteLLM is **adopt**: the proxy is built only from the MIT-licensed
part of the repository; the `enterprise/` directory is excluded and a build
check fails if any file from it ends up in the image. Our separate Gleam proxy enforces the
turn token, model policy, quota reservation and settlement. In the company
profile the gateway is mandatory and has no bypass ([chapter 10](10-models-and-compute.md)).
agentgateway is **adopt** and only enforces claims that the hub has put into
the turn token; it does not carry a second independent policy. [§11.9](11-company-infrastructure.md) selects Smokescreen (MIT)
for host-based filtering.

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
| Envoy AI Gateway | https://github.com/envoyproxy/ai-gateway | Apache-2.0 | rejected alternative | LiteLLM behind our proxy already gives OpenAI compatibility, routing and callbacks; the repository now redirects to a renamed project, which is an additional stability risk |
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
   licence summary, SBOMs (SPDX and CycloneDX per §16.5), the list of bundled model files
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

**Distribution decisions.** G0 records intended use, not permission to ship.
At G1 reconcile every shipped file, package, image and model with the inventory,
manifest, SBOM, `LICENSES/` and `NOTICE` ([§16.5](16-acceptance-and-release.md)).
Include transitive dependencies and build outputs, not test-only tools, external
servers or ideas as bundled code. Verify the licence of each weight independently
of its loader. Fail on missing grants, unknown terms or mismatches. For both
**standard** (required) and **offline** (only when claimed) deny egress by default;
the latter must also contain every required artifact and pass IS-04 (§16.3).

- PostgreSQL and pgvector use the PostgreSQL licence here; check the repository
  policy in §18.10 too. A shorter allow-list is not an implicit exception.
- SQLite's public-domain dedication is not an allow-listed SPDX licence. Git and
  Barman are not permissively licensed just because they run as separate tools.
  Do not bundle R03, K04 or X05 without a recorded ADR covering the exact pin,
  redistribution and corresponding source obligations, or an approved replacement.
  This includes the bundled backup option in §13 and disconnected media. A blocked
  dependency cannot silently disappear from the restore or installation tests.
  Release engineering owns all three decisions with legal sign-off before the first
  candidate build (hard G1 prerequisite). Test an approved build, then invalidate
  each pin or remove its decision; all affected builds must fail.
- For ideas, record a source revision (or dated edition for unversioned material)
  before borrowing. No grant assumed means no copying of text, assets or code.
  A URL alone is not an immutable pin. Recheck mixed or changing terms at the pin.

## 3.6 Versions and pinning

| Artifact | Pinned by | Recorded in | Changed by |
|---|---|---|---|
| Hub release (Gleam and bridge) | `manifest.toml`, `mix.lock` and image digest | release manifest | hub maintainers through a normal release |
| Runtime image (Kumoren Engine) | image digest | runtime manifest, per-team pin in the hub | runtime rollout with eval gate ([chapter 6](06-hermes-lifecycle.md)) |
| Hindsight, LiteLLM, agentgateway, egress proxy | release tag and image digest | chart values and release manifest | platform team, with the tests listed in 3.3.4 |
| Embedding and reranker models | file digest | release manifest | re-embed into a new bank version |
| Idea sources | commit or version at the time of borrowing (Unity Catalog ontology `b71d00c6`; Multica v0.17.0 of 18 December 2026) | this chapter | when the idea is revisited; our code does not follow upstream changes |
| Charts (Kumoren, CloudNativePG option) | chart version and digest | umbrella chart `Chart.lock` | installer release |

Upgrade responsibility follows the layer unless the table above names a more
specific owner: Hub maintainers for Hub, Identity and Channels, UI maintainers
for UI, runtime maintainers for Agent runtime, and platform maintainers for
Data, Memory, Knowledge, Gateways, Compute, Delivery, Observability, Operations
and Release. Pin tools and protocol revisions as well as shipped code.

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

**Required before G1.** Hub maintainers must attach a dated report under
`docs/spec/measurements/` to the release evidence. Record revisions, hardware,
load, session count, baseline, memory budget and numeric throughput and recovery
targets before starting. For each of the five rows include the procedure, trace,
expected and observed outcome and pass/fail; report peak memory per session,
events/s and reconnect-to-resync time with units. A missing row, failed check or
budget miss blocks G1 until a successful repeat. The recorded Gleam and Oban runs
and [local turn probes](upstream-boundaries.md#5-local-turn-probes--evidence-not-release-tests)
are narrower checks. No completed three-day report is claimed here.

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
| 9 | agentgateway and MCP adopt; Dictator idea for approvals; vault, catalog and decisions own; choose the egress proxy before install | included; Smokescreen confirmed in §11.9 | 3.2, 3.3.6 |
| 10 | LiteLLM MIT core adopt; policy proxy, reservation and settlement own; Databricks system tables idea; URL and licence of embedding weights in the manifest | included | 3.2, 3.5 |
| 11 | GitLab Runner idea; Kubernetes Jobs and Podman adopt; Job API, executors, grants, limits own; agent-sandbox option | included; agent-sandbox moved to "later option" because it adds a CRD controller | 3.2, 3.4 |
| 12 | PostgreSQL, pgvector, S3 API, Secrets adopt; CloudNativePG and SeaweedFS options; indexes, restore, KMS adapter own | included | 3.2 data rows |
| 13 | Helm and Compose adopt; chart, preflight, reconcile, migration and Mattermost adapter own | included | 3.2 delivery and channel rows |
| 14 | OpenTelemetry adopt, ClickHouse optional; decision log, cost metrics, eval sets and release criteria own | included; ClickHouse is "later", not a v1 option | 3.2, 3.4 |
| 15 | Extension through public API is not a fork: name version, extension point and update owner for Hindsight and transport API for LiteLLM | included; Hermes is not integrated | 3.3.4 table |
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
| Check the Smokescreen allow-list and denied destinations | platform team | before the first install (chapter 11) |
| Verify runtime SBOM against the locked Gleam dependency graph; reject embedded foreign runtimes and plugin loaders | platform team | every runtime upgrade |
| The MCP specification is in a licence transition (MIT → Apache-2.0, documentation CC-BY-4.0); re-check before release | integrator | release |
| Per-session memory and stream lag under load | hub maintainers | three-day slice before G1 |

## 3.10 Acceptance

1. G0: run the bidirectional [§3.2.1 check](#321-g0-crosswalk-at-b15) for
   chapters 01–19, ADR-0038, credits and screens, including the AT-B15 deletion controls.
   G1 independently requires the §3.7 report and actual supply-chain evidence.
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