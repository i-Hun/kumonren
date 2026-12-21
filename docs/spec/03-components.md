# 3. Components and technologies, provenance map, licences, versions

Product surfaces:
[§19.1](19-workspace.md#191-product-boundaries-and-provenance). Executed probes:
[Gleam](gleam-probe.md), [Oban](oban-probe.md). llm_wire and Relay may be evaluated
only inside adapters, never as gateways or qualified dependencies.

## 3.1 Provenance modes

Labels are binding ([ADR-0035](../adr/0035-provenance-modes.md)); no other label may appear.

- **adopt**: upstream code or protocol (OIDC, MCP, S3 API, OTLP), unmodified; URL, licence, pin in the release manifest; we bump the pin.
- **adopt+extend**: upstream patched (patch proposed upstream); extension point plus a separate own row; re-test every bump.
- **idea**: model or vocabulary only; no code, assets or UI copied; source URL, licence or "no reuse grant", revision or dated edition, what exactly is borrowed (credit Scope).
- **own**: our code; URL = the defining chapter.
- No empty URLs. Idea rows without a revision use edition 2026-12-20; record the consulted revision before release.
- Licence = SPDX id where one exists. `Docs` = a document; rights unverified, no copying or redistribution.
- "option" in Component = never required for a v1 install.

## 3.2 Full provenance table

One row per block; see the [G0 crosswalk](#321-g0-crosswalk-at-b15).

| Layer | Component | Mode | Source | Pin, limit | Licence |
|---|---|---|---|---|---|
| Hub H01 | Erlang/OTP runtime |adopt|https://github.com/erlang/otp|| Apache-2.0 |
| Hub H02 | Gleam |adopt|https://github.com/gleam-lang/gleam|| Apache-2.0 |
| Hub H03 | glubsub |adopt|https://hexdocs.pm/glubsub/|1.2.0; local hints only; no distributed Erlang| Apache-2.0 |
| Hub H04 | gleam_stdlib |adopt|https://github.com/gleam-lang/stdlib|| Apache-2.0 |
| Hub H05 | gleam_otp |adopt|https://github.com/gleam-lang/otp|| Apache-2.0 |
| Hub H06 | Wisp |adopt|https://github.com/gleam-wisp/wisp|| Apache-2.0 |
| Hub H07 | Mist |adopt|https://github.com/rawhat/mist|| Apache-2.0 |
| Hub H08 | Elixir |adopt|https://github.com/elixir-lang/elixir|| Apache-2.0 |
| Hub H09 | Ecto |adopt|https://github.com/elixir-ecto/ecto|| Apache-2.0 |
| Hub H10 | Ecto SQL |adopt|https://github.com/elixir-ecto/ecto_sql|| Apache-2.0 |
| Hub H11 | Postgrex |adopt|https://github.com/elixir-ecto/postgrex|| Apache-2.0 |
| Hub H12 | gleam_erlang |adopt|https://github.com/gleam-lang/erlang|| Apache-2.0 |
| Hub H13 | gleam_json |adopt|https://github.com/gleam-lang/json|| Apache-2.0 |
| Hub H14 | gleam_http |adopt|https://github.com/gleam-lang/http|| Apache-2.0 |
| Hub H15 | Oban (open-source edition only) |adopt|https://github.com/oban-bg/oban|no paid Oban Pro features| Apache-2.0 |
| Hub H16 | Oban and database FFI |own|[§04](04-planes-and-contracts.md)|| Apache-2.0 (ours) |
| Hub H17 | Kubernetes API |adopt|https://kubernetes.io/docs/reference/kubernetes-api/|| Docs (protocol) |
| Hub H18 | OIDC relying party library |adopt|https://github.com/erlef/oidcc|| Apache-2.0 |
| Hub H19 | Session actor, mailbox, turn scheduling |own|[§04](04-planes-and-contracts.md)|| Apache-2.0 (ours) |
| Hub H20 | Leadership, epoch-checked mutations |own|[§04](04-planes-and-contracts.md)|| Apache-2.0 (ours) |
| Hub H21 | Checkpoints and resume (`pending_approval`, `pending_job`, `pending_call`) |own|[§04](04-planes-and-contracts.md)|| Apache-2.0 (ours) |
| Hub H22 | Wake, sleep and idle culling of agent pods |idea|https://github.com/jupyterhub/jupyterhub|6.3.0| BSD-3-Clause |
| Hub H23 | Pod lifecycle, autostop, templates per team |idea|https://github.com/coder/coder|v2.39.7| AGPL-3.0 (idea only, no code) |
| Hub H24 | Control plane / compute plane split |idea|https://docs.databricks.com/aws/en/getting-started/high-level-architecture|| Docs |
| Hub H25 | `Authorizer`, RBAC tables, grants |own|[§05](05-identity-and-security.md)|| Apache-2.0 (ours) |
| Hub H26 | Turn token minting (JWT 1–5 min) |own|[§04](04-planes-and-contracts.md)|| Apache-2.0 (ours) |
| Hub H27 | Registry of skills, MCP servers, profiles |idea|https://github.com/alibaba/nacos/blob/develop/specs/en/ai/ai-resource-model-spec.md|3.3.1| Apache-2.0 |
| Hub H28 | Team board assignment pattern |idea|https://github.com/multica-ai/multica|v0.17.0| Multica License (Apache-2.0 + additional conditions; idea only) |
| Hub H29 | Agent interaction pattern |idea|https://multica.ai/docs/agents|v0.17.0; mediated only; H41 owns B02| Docs |
| Hub H30 | Approval card and approval scopes |own|[§04](04-planes-and-contracts.md)|| Apache-2.0 (ours) |
| Hub H31 | Usage dimensions |idea|https://docs.databricks.com/aws/en/admin/system-tables/|| Docs |
| Hub H32 | Audit table and stream |own|[§04](04-planes-and-contracts.md)|| Apache-2.0 (ours) |
| Hub H33 | Executor interface, `kubernetes` and `local` executors |own|[§04](04-planes-and-contracts.md)|| Apache-2.0 (ours) |
| Hub H34 | Pull runner protocol (later, out of v1) |idea|https://docs.gitlab.com/runner/|| Docs |
| Hub H35 | Runtime API and operation ledger |own|[§04](04-planes-and-contracts.md)|| Apache-2.0 (ours) |
| Hub H36 | Agent lifecycle and rollout |own|[§06](06-hermes-lifecycle.md)|| Apache-2.0 (ours) |
| Hub H37 | Schedules |own|[§19](19-workspace.md)|owns triggers and occurrences| Apache-2.0 (ours) |
| Hub H38 | Agent Planner |own|[§19](19-workspace.md)|| Apache-2.0 (ours) |
| Hub H39 | Team board |own|[§07](07-team-agents-and-tasks.md)|| Apache-2.0 (ours) |
| Hub H40 | Kumoren Workspace |own|[§19](19-workspace.md)|| Apache-2.0 (ours) |
| Hub H41 | Delegation |own|[§07](07-team-agents-and-tasks.md)|| Apache-2.0 (ours) |
| Hub H42 | Registry and skill bundles |own|[§09](09-registry-skills-mcp.md)|| Apache-2.0 (ours) |
| Hub H43 | Models and quota ledger |own|[§10](10-models-and-compute.md)|| Apache-2.0 (ours) |
| Hub H44 | Compute job state |own|[§10](10-models-and-compute.md)|| Apache-2.0 (ours) |
| UI U01 | TypeScript |adopt|https://github.com/microsoft/TypeScript|all `kumoren-ui` code, strict mode| Apache-2.0 |
| UI U02 | Vue 3 |adopt|https://github.com/vuejs/core|| MIT |
| UI U03 | Nuxt (SPA mode, `ssr: false`) |adopt|https://github.com/nuxt/nuxt|| MIT |
| UI U04 | Pinia |adopt|https://github.com/vuejs/pinia|| MIT |
| UI U05 | Nuxt UI |adopt|https://github.com/nuxt/ui|| MIT |
| UI U06 | Reka UI (under Nuxt UI) |adopt|https://github.com/unovue/reka-ui|| MIT |
| UI U07 | TanStack Virtual |adopt|https://github.com/TanStack/virtual|| MIT |
| UI U08 | Server-Sent Events |adopt|https://html.spec.whatwg.org/multipage/server-sent-events.html|| Web standard |
| UI U09 | openapi-typescript and openapi-fetch |adopt|https://github.com/openapi-ts/openapi-typescript|| MIT |
| UI U10 | CodeMirror 6 merge view |adopt|https://code.haverbeke.berlin/codemirror/merge|| MIT |
| UI U11 | markdown-it |adopt|https://github.com/markdown-it/markdown-it|| MIT |
| UI U12 | DOMPurify |adopt|https://github.com/cure53/DOMPurify|| MPL-2.0 or Apache-2.0 (Apache-2.0 chosen) |
| UI U13 | `@nuxtjs/i18n` |adopt|https://github.com/nuxt-modules/i18n|| MIT |
| UI U14 | Vitest |adopt|https://github.com/vitest-dev/vitest|| MIT |
| UI U15 | Playwright |adopt|https://github.com/microsoft/playwright|| Apache-2.0 |
| UI U16 | oasdiff (CI) |adopt|https://github.com/oasdiff/oasdiff|| Apache-2.0 |
| UI U17 | Screens, stores, event client, log view, approval card, Markdown pipeline configuration, user schedules |own|[§17](17-web-ui.md)|| Apache-2.0 (ours) |
| UI U18 | Chat interaction patterns (streaming, tool blocks, stop) |idea|https://github.com/LibreChat-AI/LibreChat|| MIT |
| UI U19 | Confirmation and call-limit patterns |idea|https://github.com/TelegramMessenger/Dictator/blob/main/docs/architecture.md|| MIT |
| UI U20 | Workspace, Planner and Schedules views |own|[§19](19-workspace.md)|| Apache-2.0 (ours) |
| UI U21 | Workspace session UX |idea|https://github.com/stablyai/orca|v1.4.315; sessions only; not Team board, code or assets| MIT |
| UI U22 | Nuxt test utils |adopt|https://github.com/nuxt/test-utils|| MIT |
| UI U23 | axe-core |adopt|https://github.com/dequelabs/axe-core|| MPL-2.0 |
| UI U24 | WCAG 2.2 |adopt|https://www.w3.org/TR/WCAG22/|| W3C document licence |
| Data D01 | PostgreSQL 16+ |adopt|https://www.postgresql.org/docs/|| PostgreSQL |
| Data D02 | pgvector |adopt|https://github.com/pgvector/pgvector|| PostgreSQL |
| Data D03 | CloudNativePG (option, bundled database) |adopt|https://github.com/cloudnative-pg/cloudnative-pg|| Apache-2.0 |
| Data D04 | S3 API (object store protocol) |adopt|https://docs.aws.amazon.com/AmazonS3/latest/API/Welcome.html|| Docs (protocol) |
| Data D05 | SeaweedFS (option, bundled object store for pilots and single node) |adopt|https://github.com/seaweedfs/seaweedfs|production uses the customer's S3| Apache-2.0 |
| Data D06 | Kubernetes Secrets |adopt|https://kubernetes.io/docs/concepts/configuration/secret/|| Apache-2.0 |
| Data D07 | External Secrets Operator (option) |adopt|https://github.com/external-secrets/external-secrets|| Apache-2.0 |
| Data D08 | KMS adapter and key wrapping |own|[§05](05-identity-and-security.md)|| Apache-2.0 (ours) |
| Agent runtime R01 | Hermes Agent |idea|https://github.com/NousResearch/hermes-agent|`1a58f091`; no dependency| MIT |
| Agent runtime R02 | Minimal reasoning loop |idea|https://github.com/microsoft/FreeHand/blob/deb58939a78916349ffe50c50deeae555c7e770f/src/freehand/runtime/agent.py#L1869-L2000|| MIT (no code shipped) |
| Agent runtime R03 | SQLite |adopt|https://sqlite.org/copyright.html|disposable cache; never hub or recovery state| Public domain (not an SPDX licence; distribution blocked pending ADR) |
| Agent runtime R04 | Kumoren Engine (`kumoren-runtime`) |own|[§06](06-hermes-lifecycle.md)|| Apache-2.0 (ours) |
| Agent runtime R05 | Terminal backend and `terminal` container |own|[§06](06-hermes-lifecycle.md)|team shell off; `kumoren-exec` file boundary, no turn token, no listening sockets| Apache-2.0 (ours) |
| Agent runtime R06 | Snapshot and restore protocol |own|[§13](13-operations-and-recovery.md)|two archives, one manifest| Apache-2.0 (ours) |
| Agent runtime R07 | Engine memory client |own|[§06](06-hermes-lifecycle.md)|| Apache-2.0 (ours) |
| Agent runtime R08 | zstd |adopt|https://github.com/facebook/zstd|| BSD-3-Clause selected |
| Memory M01 | Hindsight memory service |adopt|https://github.com/vectorize-io/hindsight|| MIT |
| Memory M02 | Hindsight tenant and operation validator extensions |own|[§08](08-memory-and-knowledge.md)|| Apache-2.0 (ours) |
| Memory M03 | MemoryPort, adapters, Hub memory API, ACL filter, proposals, steward flow |own|[§08](08-memory-and-knowledge.md)|ops `prefetch`, `retain`, `propose`, `forget`, `export`; provenance, ACL intersection| Apache-2.0 (ours) |
| Memory M04 | Embedding model `multilingual-e5-small` |adopt|https://huggingface.co/intfloat/multilingual-e5-small|| MIT |
| Memory M05 | Reranker FlashRank |adopt|https://github.com/PrithivirajDamodaran/FlashRank|| Apache-2.0 |
| Knowledge K01 | Ontology of knowledge pages (pages, snippets, owners, domains) |idea|https://github.com/unitycatalog/unitycatalog/tree/ontology|`b71d00c6`| Apache-2.0 |
| Knowledge K02 | Platform knowledge, governed pages, Git history, API and MCP |own|[§08](08-memory-and-knowledge.md)|| Apache-2.0 (ours) |
| Knowledge K03 | Connectors (Markdown, git) |own|[§08](08-memory-and-knowledge.md)|| Apache-2.0 (ours) |
| Knowledge K04 | Git |adopt|https://github.com/git/git|| GPL-2.0-only (distribution blocked pending ADR) |
| Knowledge K05 | Domain ontology |idea|https://docs.databricks.com/aws/en/unity-ontology/|| 2026-12-20 consulted edition; rights unverified; no redistribution |
| Knowledge K06 | Incremental wiki |idea|https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f|| 2026-12-20 consulted edition; rights unverified; no redistribution |
| Knowledge K07 | Hybrid knowledge lookup |idea|https://github.com/garrytan/gbrain|| 2026-12-20 consulted edition; rights unverified; no redistribution |
| Gateways G01 | LiteLLM proxy (MIT core only) |adopt|https://github.com/BerriAI/litellm|| MIT (core); `enterprise/` directory excluded from the build |
| Gateways G02 | Kumoren Gleam policy proxy |own|[§10](10-models-and-compute.md)|| Apache-2.0 (ours) |
| Gateways G03 | agentgateway (MCP gateway) |adopt|https://github.com/agentgateway/agentgateway|| Apache-2.0 |
| Gateways G04 | Model Context Protocol |adopt|https://modelcontextprotocol.io/|| Apache-2.0 (new contributions; older parts MIT) |
| Gateways G05 | MCP hub: vault, catalog, `search → describe → call`, output truncation |own|[§09](09-registry-skills-mcp.md)|| Apache-2.0 (ours) |
| Gateways G06 | Egress proxy (Smokescreen) |adopt|https://github.com/stripe/smokescreen|allow-list by domain name per agent profile and job| MIT |
| Gateways G07 | DSSE |adopt|https://github.com/secure-systems-lab/dsse|| Docs (specification only; no implementation rights assumed) |
| Gateways G08 | OCI distribution |adopt|https://github.com/opencontainers/distribution-spec|| Apache-2.0 |
| Gateways G09 | Chat completions wire format |adopt|https://platform.openai.com/docs/api-reference/chat|| Docs (API) |
| Identity I01 | OpenID Connect Core 1.0 |adopt|https://openid.net/specs/openid-connect-core-1_0.html|| Docs (specification) |
| Identity I02 | Keycloak (option, bundled IdP) |adopt|https://github.com/keycloak/keycloak|| Apache-2.0 |
| Identity I03 | `IdpStatus` adapter and background start check |own|[§05](05-identity-and-security.md)|| Apache-2.0 (ours) |
| Identity I04 | Offline grants, break-glass, service agent ownership |own|[§05](05-identity-and-security.md)|| Apache-2.0 (ours) |
| Identity I05 | JWT |adopt|https://www.rfc-editor.org/rfc/rfc7519|| IETF Trust (specification) |
| Identity I06 | JOSE |adopt|https://github.com/potatosalad/erlang-jose|| MIT |
| Identity I07 | OTP crypto |adopt|https://www.erlang.org/doc/apps/crypto/crypto.html|| Apache-2.0 |
| Identity I08 | OAuth authorization code with PKCE |adopt|https://datatracker.ietf.org/doc/html/draft-ietf-oauth-v2-1|pin draft revision| IETF Trust (specification) |
| Compute C01 | Kubernetes (pods, Jobs, NetworkPolicy, RuntimeClass) |adopt|https://github.com/kubernetes/kubernetes|| Apache-2.0 |
| Compute C02 | Kubernetes Jobs as job backend |adopt|https://kubernetes.io/docs/concepts/workloads/controllers/job/|| Apache-2.0 |
| Compute C03 | Job spec `kumoren.dev/job/v1` |own|[§10](10-models-and-compute.md)|| Apache-2.0 (ours) |
| Compute C04 | Podman (rootless, single-node `local` executor) |adopt|https://github.com/podman-container-tools/podman|| Apache-2.0 |
| Compute C05 | gVisor (option, `runtimeClassName`) |adopt|https://github.com/gvisor/gvisor|| Apache-2.0 |
| Compute C06 | Kata Containers (option, `runtimeClassName`) |adopt|https://github.com/kata-containers/kata-containers|| Apache-2.0 |
| Delivery L01 | Helm |adopt|https://github.com/helm/helm|| Apache-2.0 |
| Delivery L02 | Kumoren umbrella chart |own|[§12](12-installation.md)|| Apache-2.0 (ours) |
| Delivery L03 | Docker Compose (single-node mode) |adopt|https://github.com/docker/compose|`compose.yaml` for single node| Apache-2.0 |
| Delivery L04 | Installer CLI, preflight, postflight, reconcile |own|[§12](12-installation.md)|| Apache-2.0 (ours) |
| Delivery L05 | OCI image layout |adopt|https://github.com/opencontainers/image-spec|| Apache-2.0 |
| Channels T01 | Mattermost REST and WebSocket API |adopt|https://developers.mattermost.com/api-documentation/|| Docs (API); the server itself is run by the customer |
| Channels T02 | Mattermost channel adapter |own|[§07](07-team-agents-and-tasks.md)|| Apache-2.0 (ours) |
| Channels T03 | Interactive messages |adopt|https://developers.mattermost.com/integrate/plugins/interactive-messages/|| Docs (API) |
| Channels T04 | Company Mattermost endpoint |adopt|https://github.com/mattermost/mattermost|| API only; server under separate edition terms (not shipped) |
| Observability O01 | OpenTelemetry (OTLP, Erlang SDK) |adopt|https://github.com/open-telemetry/opentelemetry-erlang|| Apache-2.0 |
| Observability O02 | Prometheus metrics format |adopt|https://github.com/prometheus/prometheus|| Apache-2.0 |
| Observability O03 | ClickHouse (later, option) |adopt|https://github.com/ClickHouse/ClickHouse|| Apache-2.0 |
| Observability O04 | Eval harness, regression gate, release criteria |own|[§14](14-performance-and-quality.md)|| Apache-2.0 (ours) |
| Operations X01 | Infrastructure contract |own|[§11](11-company-infrastructure.md)|| Apache-2.0 (ours) |
| Operations X02 | Recovery and drills |own|[§13](13-operations-and-recovery.md)|| Apache-2.0 (ours) |
| Operations X03 | Capacity and alerts |own|[§14](14-performance-and-quality.md)|| Apache-2.0 (ours) |
| Operations X04 | Migration and old-hub export adapter |own|[§15](15-pilot-and-rollout.md)|| Apache-2.0 (ours) |
| Operations X05 | Barman |adopt|https://github.com/EnterpriseDB/barman|| GPL-3.0 family (verify exact grant; no distribution without ADR) |
| Release Q01 | Release pipeline and acceptance runner |own|[§16](16-acceptance-and-release.md)|| Apache-2.0 (ours) |
| Release Q02 | Compatibility matrix and contract harness |own|[§18](18-repositories.md)|| Apache-2.0 (ours) |
| Release Q03 | cosign |adopt|https://github.com/sigstore/cosign|| Apache-2.0 |
| Release Q04 | Locust |adopt|https://github.com/locustio/locust|| MIT |
| Release Q05 | Toxiproxy |adopt|https://github.com/Shopify/toxiproxy|| MIT |
| Release Q06 | kind |adopt|https://github.com/kubernetes-sigs/kind|| Apache-2.0 |
| Release Q07 | Syft |adopt|https://github.com/anchore/syft|| Apache-2.0 |
| Release Q08 | Grype |adopt|https://github.com/anchore/grype|| Apache-2.0 |
| Design A01 | Idempotency header |idea|https://datatracker.ietf.org/doc/draft-ietf-httpapi-idempotency-key-header/|| IETF Trust (draft) |
| Design A02 | Status checks |idea|https://www.rfc-editor.org/rfc/rfc7662|| IETF Trust (specification) |
| Design A03 | Provisioning (later) |idea|https://www.rfc-editor.org/rfc/rfc7644|| IETF Trust (specification) |
| Design A04 | Approval scopes |idea|https://docs.anthropic.com/en/docs/claude-code/iam|| Docs |
| Design A05 | Vault comparison |idea|https://github.com/danielberkompas/cloak|| MIT |
| Design A06 | MCP record exchange |idea|https://github.com/modelcontextprotocol/registry|v1.8.41| Apache-2.0 / MIT during relicensing |
| Design A07 | Pool tags |idea|https://docs.databricks.com/aws/en/admin/clusters/policies|| Docs |
| Design A08 | Attestation structure |idea|https://slsa.dev/spec/v1.0/provenance|| Community Specification License 1.0 |
| Design A09 | Licence layout |idea|https://reuse.software/spec/|| CC-BY-SA-4.0 (docs) |
| Design A10 | Product packaging |idea|https://gitlab.com/gitlab-org/omnibus-gitlab|| MIT (core only) |
| Design A11 | Chart split |idea|https://gitlab.com/gitlab-org/charts/gitlab|| MIT (core only) |
| Design A12 | Release mapping |idea|https://docs.gitlab.com/charts/installation/version_mappings/|| Docs |
| Design A13 | Extension repositories |idea|https://github.com/backstage/community-plugins|| Apache-2.0 |
| Design A14 | Contract publication |idea|https://github.com/kubernetes/kubernetes/tree/master/staging|| Apache-2.0 |
| Design A15 | Version skew |idea|https://kubernetes.io/releases/version-skew-policy/|| Docs |
| Design A16 | Monorepo comparison |idea|https://github.com/grafana/grafana|| AGPL-3.0 (idea only) |
| Design A17 | Chart cadence |idea|https://github.com/argoproj/argo-helm|| Apache-2.0 |
| Design A18 | Specialist continuity |idea|https://t.me/robofuture/192|| No reuse grant assumed |
| Design A19 | Parallel work |idea|https://youtu.be/Cr7MtQMvYZY|| No reuse grant assumed |
| Design A20 | Experiment history |idea|https://t.me/robofuture/184|| No reuse grant assumed |
| Design A21 | Specialist roles |idea|https://github.com/Rai220/crew_template|| No reuse grant assumed |
| Design A22 | Scenario grouping |idea|https://www.jimmybogard.com/vertical-slice-architecture/|| Docs |
| Design A23 | Adapter boundaries |idea|https://alistair.cockburn.us/hexagonal-architecture/|| Docs |

### 3.2.1 G0 crosswalk (AT-B15)

Each line is a set of required bindings; ranges include both ends. Cedar and O03
are later options, not in a v1 bill of materials. Rejected products go in §3.4, never in a
release manifest; bindings document provenance, not installation.

| Chapter | Required inventory keys |
|---|---|
| [01](01-scope.md) | H01–H02 H05–H07 H10 H11 H15 H24 H25 H27 H28 H33 H37 H38 H39 H40 R01 R04 U01 U02 U03 U04 U05 U21 M01 K01 G01 G02 G03 I02 T01 O03 |
| [02](02-roles-and-journeys.md) | H25 H30 I04 T01 T02 U02 U03 U04 U05 U17 U24 I01 R01 |
| [03](03-components.md) | H01–H18 H24 U01–U24 D01–D08 R01–R08 M01–M05 G01–G09 Q01 |
| [04](04-planes-and-contracts.md) | H01–H17 H19–H21 H24 H25 H26 H30 H32 H33 H35 I05 U08 U19 D01 R01 R04 R05 R06 G01 G02 G03 T01 C01 C02 A01 |
| [05](05-identity-and-security.md) | H18 H25 H26 H30 I01–I07 D08 T03 G01 G02 G03 G05 A02–A05 |
| [06](06-hermes-lifecycle.md) | H05 H17 H22 H23 H36 D04 R01–R08 C01 U19 |
| [07](07-team-agents-and-tasks.md) | H15 H28 H29 H39 H41 R01 R04 T01–T03 U02–U05 U19 |
| [08](08-memory-and-knowledge.md) | D01 D02 R01 R07 M01–M05 K01–K07 |
| [09](09-registry-skills-mcp.md) | H27 H42 G03 G04 G05 G07 G08 I07 I08 Q03 R01 A06 |
| [10](10-models-and-compute.md) | H15 H21 H31 H33 H34 H43 H44 G01 G02 G09 D04 C01–C06 A07 |
| [11](11-company-infrastructure.md) | C01 D01 D02 D04 D06 D07 D08 G06 I01 X01 |
| [12](12-installation.md) | H11 H18 D03 D05 I01 I02 I03 C01 L01–L05 X01 |
| [13](13-operations-and-recovery.md) | D01 D03 D04 D08 H15 K04 L01 M01 R06 X02 X05 A05 |
| [14](14-performance-and-quality.md) | O01 O02 O04 Q04–Q06 X03 |
| [15](15-pilot-and-rollout.md) | T01 T02 T04 X04 |
| [16](16-acceptance-and-release.md) | O04 Q01 Q03 Q06–Q08 A08 A09 |
| [17](17-web-ui.md) | U01–U24 H30 H37–H40 |
| [18](18-repositories.md) | H02 H05 H06 H07 H10 H15 U02–U05 U09 U16 G01 G02 G03 R01 L01 L03 Q02 Q03 A10–A17 A22 A23 |
| [19](19-workspace.md) | H19 H37–H40 U17 U20 U21 R06 A18–A21 |

Each ADR-0038 owner resolves to **own** code. H16 owns the queue boundary over H15
and the transaction boundary over H10 (connection, `Repo.transaction`, migrations
only). H37 Schedules owns trigger definitions and occurrences; H16 only enqueues and
owns no schedules or Planner admission. M03 calls M01 only through M02. G01 hooks
bind to G02. Per-call MCP authorization is the hub's G05 behind G03's configured
external authorization, not patched agentgateway code.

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

A screen row is not a read grant. Screen 12 edits an agent schedule and grant; 23 lists
accessible schedules; 22 is not 09. Screen 24 links sessions, not R06 archives; no
project link or preview enables a team shell.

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

**Completeness test (G0, text only).** Enumerate chapters, ADR owners, §19.1
surfaces and paired HTML/PNG screens independently, before reading this index; resolve
aliases to one upstream. Compare edges: a missing chapter, owner, screen, component,
credit or edge fails G0 even if another line uses that key. Reject duplicate keys, orphan rows, missing fields,
substituted mode, licence or source, and extensions without an owner; ideas match URL,
licence and scope in [credits](../references.md). Deletion controls, each failing alone with the edge
named: remove H38; unlink U21 from screen 24; replace the Multica terms with plain
Apache-2.0. A new surface adds its bindings in the same change.

## 3.3 Core, adapter and idea per layer

Extension is not a fork.

### 3.3.1 Hub

- Own code on libraries pinned by `manifest.toml` and `mix.lock`; no fork. Oban rules: [§4.11.4](04-planes-and-contracts.md#4114-oban-under-leadership).
- Gleam decoder rejects malformed `Oban.Worker` payloads without effects; permanent errors discard, transient ones retry (bounded).
- Domain SQL and `Oban.insert` run on the same Repo in one process; explicit rollback on either error. No spawned task, second driver or custom queue.
- Delivery can repeat: fence domain writes by current epoch, operation identity and expected state, never by job uniqueness alone.
- A paid Oban feature dependency fails the §3.5 build check. No JupyterHub, Coder or Databricks code.

### 3.3.2 UI

- `kumoren-ui` is a separate Nuxt SPA (Vue 3, Pinia, Nuxt UI), a static bundle served by the hub ([ADR-0036](../adr/0036-web-ui-vue-nuxt-pinia.md), [§17.2](17-web-ui.md#172-building-blocks-and-provenance)); no Phoenix LiveView or Lustre.
- UI libraries are **adopt**, lockfile-pinned; a new JS library needs an adopt row before release.

### 3.3.3 Data

- `hub` and `oban` share one database; Hindsight has its own. CloudNativePG CRDs are a prior cluster-admin step.
- Only the hub speaks S3, also during install. Restore (`ListBucketVersions`, `GetObjectVersion`) and purge (`ListBucketVersions`, `DeleteObjectVersion`) are scoped to authorized prefixes; no other version administration.
- Ordinary hub ([identities per operation](11-company-infrastructure.md#118-object-storage)): `ListBucket` (installation prefix), `GetBucketVersioning` (bucket), `GetObject`, `PutObject`, `DeleteObject`, `AbortMultipartUpload` (owned keys). No S3 keys or signed S3 URLs to pods, jobs, browsers or installer clients.
- A hub probe role tests both plus current-object operations on an isolated prefix (write twice, read old version, delete both by ID, no versions or markers left) and names each missing permission.

### 3.3.4 Agent runtime

- Kumoren Engine is **own**. Hermes is a historical reference ([probe](hermes-probe.md)): no embedding, fork, second engine, hooks, plugins or self-update.
- The platform enforces audit, budgets, approvals and checkpoints; users select and may request a model change; no default model, no silent fallback.
- The hub verifies the original snapshot, filters it before pod delivery and signs the view (source manifest digest, generation, exclusions, output digests); ACLs rechecked at delivery, unknown denies; no original reaches the pod. Boundary: [§6.3](06-hermes-lifecycle.md#63-agent-and-terminal-boundary-closes-b05).
- Engine images pinned by digest, globally or per team; changes pass replay, continuation and eval gates (eval before global rollout).
- Upgrade gates (platform team unless noted): Hindsight tag (v1.3.3, [ADR-0020](../adr/0020-memory-layer.md)) + digest, migrations a separate step; LiteLLM quota tests before rollout; agentgateway configuration only (JWT providers, routes, authorization rules); Nuxt/Nuxt UI/Vue/Pinia: UI maintainers run [§17.11](17-web-ui.md#1711-testing) before each bump.

### 3.3.5 Memory and knowledge

- Hindsight is **adopt** behind the hub; pods never reach it. If M02 needs a patch, the row becomes **adopt+extend**.
- A model change re-embeds into a new bank version. The Unity Catalog server is not run.

### 3.3.6 Gateways

- LiteLLM is built from its MIT part only; a build check fails on any `enterprise/` file.
- G02 enforces turn token, model policy, reservation and settlement; no bypass in the company profile.
- agentgateway is configuration only and enforces hub claims; no second policy ([§9.9](09-registry-skills-mcp.md#99-mcp-call-authorization-through-agentgateway)).

### 3.3.7 Identity, compute, delivery, channels, observability

- Company IdP is the default issuer; Keycloak only without one. gVisor and Kata are never default. No operator, no own CRDs.
- Not shipped: Mattermost and Prometheus servers, ClickHouse (not v1), U23, Q03–Q08.

## 3.4 Considered and not used

Never re-add silently: MinIO (AGPL-3.0), Multica server, Unity Catalog and Nacos servers (ideas only), Envoy AI Gateway, Backstage; later: Cedar, Kueue, agent-sandbox, GitLab Runner, bundled ClickHouse.

## 3.5 Licence policy and supply chain

1. Shipped licences: Apache-2.0, MIT, BSD-2/3-Clause, PostgreSQL, ISC, MPL-2.0 (file-level, unmodified); others need an ADR.
2. AGPL, SSPL, BSL, source-available, Elastic, field-of-use or hosting conditions, LiteLLM `enterprise/`: **idea** rows only. Multica is idea only: its licence (Apache-2.0 plus hosting, embedding and branding conditions) cannot be passed on; no code, UI resource or asset is copied. H28/H29 match the [credit](../references.md).
3. A clean public build without private registries succeeds on every release branch.
4. Manifest per image: digest, licence, SBOMs (SPDX, CycloneDX), model files with URL, licence and digest, outbound-call switch.
5. Telemetry and update calls are off by default; postflight sees no egress outside the allow-list.
6. CI licence scan (Gleam manifests, `mix.lock`, UI lockfile, Hindsight and LiteLLM images) fails on unknown licences.
7. Idea-derived modules: no foreign copyright header; CI similarity check.
8. At G1 reconcile every shipped file, transitive package, build output, image and model with inventory, manifest, SBOM, `LICENSES/` and `NOTICE` ([§16.5](16-acceptance-and-release.md)); check weights apart from loaders. Fail on missing grants, unknown terms or mismatches.
9. **standard** and claimed **offline** profiles deny egress by default; offline also contains every required artifact and passes IS-04.
10. PostgreSQL/pgvector use the PostgreSQL licence; also check §18.10. A shorter allow-list is not an implicit exception.
11. SQLite's public-domain dedication is not an allow-listed SPDX licence; Git and Barman are not permissive because they run as separate tools. R03, K04, X05 (also §13 backups and offline media) are not bundled without an ADR on exact pin, redistribution and source obligations, or an approved replacement; release engineering and legal decide before the first candidate build (hard G1 prerequisite). They never silently leave restore or install tests. Test an approved build, then invalidate each pin or remove its decision: all affected builds fail.
12. Ideas pin a revision or dated edition before borrowing; a URL alone is not a pin; recheck mixed or changing terms at the pin. No grant, no copying.

## 3.6 Versions and pinning

- Pins: hub `manifest.toml`, `mix.lock`, digest; Engine digest per team; services tag + digest; models file digest; charts `Chart.lock`; tools and protocol revisions too.
- Idea sources: revision at borrowing (UC `b71d00c6`, Multica v0.17.0); changed only when revisited; our code does not follow upstream.
- Owners: hub maintainers (Hub, Identity, Channels), UI, runtime, platform (other layers).
- No `latest` or floating ranges; one tested change per upgrade; downgrade path for schema migrations ([§13](13-operations-and-recovery.md)).

## 3.7 Backend measurements (ADR-0018)

Three-day backend slice ([ADR-0018](../adr/0018-hub-and-ui-elixir-liveview.md)); UI checks are [§17.11](17-web-ui.md#1711-testing).

| Probe | Passes when |
|---|---|
| OIDC | code flow against a real issuer in the hub (BFF), cookie session, refresh and expiry |
| Pod watch | agent pod state changes reach an SSE topic from the Kubernetes watch |
| Token stream | model tokens arrive on SSE at stream speed; Stop works mid-stream |
| Reconnect | after a drop the client resyncs by cursor; a pending approval is **not** sent twice |
| Log stream | 5,000 log lines over SSE without the client falling behind |

Before G1 hub maintainers attach a dated report under `docs/spec/measurements/`, recording upfront revisions, hardware, load, session count, baseline, memory budget, numeric throughput and recovery targets. Per row: procedure, trace, expected and observed outcome, pass/fail; report peak memory per session, events/s and reconnect-to-resync time with units. A missing row, failed check or budget miss blocks G1 until a successful repeat; misses mean tuning and remeasurement, not another stack selection.

## 3.8 Review §4 wishes: decisions

Applied in §3.2–§3.6.

## 3.9 Open items

- MCP spec licence transition (MIT → Apache-2.0, docs CC-BY-4.0): integrator, before release.
- Smokescreen allow-list and denied destinations: platform team, before first install.
- UI licences: UI maintainers, each lockfile bump.
- Runtime SBOM vs locked Gleam graph, reject foreign runtimes and plugin loaders: platform team, each runtime upgrade.
- Per-session memory and stream lag under load: hub maintainers, three-day slice before G1.

## 3.10 Acceptance

1. G0: bidirectional [§3.2.1](#321-g0-crosswalk-at-b15) check passes for chapters 01–19, ADR-0038, credits and screens, with deletion controls. G1 also needs the §3.7 report and supply-chain evidence.
2. Non-own URLs return HTTP 200 after redirects at release; own rows link a chapter.
3. adopt+extend rows name an extension point and have an own row.
4. Clean public build produces all images; licence scan clean.
5. No LiteLLM `enterprise/` or Multica files; similarity check clean.
6. Manifest per §3.5 item 4 for each image and model file.
7. Postflight: no egress outside the allow-list with default telemetry.
8. §3.7 report: all five probes pass; memory, event throughput and reconnect compared to baseline.

## 3.11 Decision records

Created [ADR-0035](../adr/0035-provenance-modes.md) (closes B15). [ADR-0036](../adr/0036-web-ui-vue-nuxt-pinia.md) supersedes the UI part of ADR-0018.
