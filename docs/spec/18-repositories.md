# 18. Repositories and release boundaries

Purpose. This chapter decides how Kumoren's source code is split into repositories, which repository
owns which data and which contract, and how the parts are released and rolled back independently
while one installable distribution stays coherent. The owner asked for several repositories instead
of a monolith, and the UI is now a separate single-page application. The chapter evaluates the
recommended split, compares it with a separate Skills Hub service, fixes the cross-repository
contracts with an N/N−1 rule, and defines CI, licences and the compatibility matrix. The decision
record is [ADR-0037](../adr/0037-repository-boundaries.md).

## 18.1 Building blocks and provenance

| Component | Provenance | Used for |
|---|---|---|
| GitLab Omnibus and GitLab Helm chart split | idea — https://gitlab.com/gitlab-org/omnibus-gitlab, https://gitlab.com/gitlab-org/charts/gitlab | the product code and the distribution artefacts live in separate repositories with their own versions |
| GitLab chart version mappings | idea — https://docs.gitlab.com/charts/installation/version_mappings/ | a published table that maps distribution versions to component versions |
| Backstage community plugins | idea — https://github.com/backstage/community-plugins | extensions live outside the core repository and declare which core versions they support |
| Kubernetes staging repositories | idea — https://github.com/kubernetes/kubernetes/tree/master/staging | shared contract code has one source of truth and is published to consumers, not copied by hand |
| Kubernetes version skew policy | idea — https://kubernetes.io/releases/version-skew-policy/ | the written skew rule between components (our N/N−1 rule) |
| Grafana monorepo | idea (counter-example) — https://github.com/grafana/grafana | the case where one repository is the right answer; used to state when we would merge back |
| oasdiff | adopt — https://github.com/oasdiff/oasdiff | breaking-change check of the hub OpenAPI document in CI |
| openapi-typescript | adopt — https://github.com/openapi-ts/openapi-typescript | TypeScript types for `kumoren-ui` generated from the hub OpenAPI document |
| Vue 3 | adopt — https://github.com/vuejs/core | UI framework of `kumoren-ui` |
| Nuxt | adopt — https://github.com/nuxt/nuxt | application framework of `kumoren-ui`, built as a static SPA |
| Pinia | adopt — https://github.com/vuejs/pinia | client state store of `kumoren-ui` |
| Nuxt UI | adopt — https://github.com/nuxt/ui | component library of `kumoren-ui` |
| Gleam | adopt — https://github.com/gleam-lang/gleam | hub and Engine on BEAM OTP, supervised with `gleam_otp` |
| Wisp | adopt — https://github.com/gleam-wisp/wisp | HTTP API |
| Mist | adopt — https://github.com/rawhat/mist | HTTP server and SSE |
| Oban OSS | adopt — https://github.com/oban-bg/oban | hub jobs through a thin Elixir bridge |
| Ecto SQL | adopt — https://github.com/elixir-ecto/ecto_sql | sole PostgreSQL bridge with Postgrex |
| Hermes Agent | idea — https://github.com/NousResearch/hermes-agent | historical functional reference only |
| agentgateway | adopt — https://github.com/agentgateway/agentgateway | MCP gateway; `kumoren-mcp` holds its configuration and policies, not its code |
| LiteLLM (MIT core) | adopt — https://github.com/BerriAI/litellm | isolated transport behind the policy proxy (see 18.3.5) |
| Kumoren Gleam policy proxy | own, no reference | sole model client of Gateway API: `usage:reserve`/`usage:settle` calls, kept in `kumoren-mcp` |
| Helm | adopt — https://github.com/helm/helm | Kubernetes distribution in `kumoren` |
| Docker Compose | adopt — https://github.com/docker/compose | single-host distribution in `kumoren` |
| cosign | adopt — https://github.com/sigstore/cosign | signatures of images and charts of every repository |
| argo-helm | idea — https://github.com/argoproj/argo-helm | a chart repository separate from the product repository, released on its own cadence |
| Compatibility matrix, release train, contract test harness | own, no reference | 18.6, 18.7 |

No new mandatory service and no fork come from this chapter. Every repository below produces
artefacts that already existed in the single-repository plan: one hub release, one UI bundle, one
runtime image layer, gateway configuration and a chart. Splitting changes where code lives and
how it is versioned. It does not change what runs in the cluster.

## 18.2 What is being decided

Three questions are separate and must not be mixed:

1. **Runtime topology**: which processes run. This is fixed by
   [04-planes-and-contracts.md](04-planes-and-contracts.md#42-planes-and-trust-zones) and is not changed
   here. The browser loads a static SPA (`kumoren-ui`)
   and talks to the hub through its public API. The hub
   runs on Gleam/BEAM. The UI part of [ADR-0018](../adr/0018-hub-and-ui-elixir-liveview.md) is superseded by
   [ADR-0036](../adr/0036-web-ui-vue-nuxt-pinia.md) (UI specified in [17-web-ui.md](17-web-ui.md)).
   The hub language is settled by ADR-0018.
2. **Source topology**: which repositories exist and what each owns. This chapter decides it.
3. **Release topology**: how versions of the parts combine into one installable Kumoren version.
   This chapter decides it too (18.6, 18.7).

The diagram [diagrams/trust-zones.png](diagrams/trust-zones.png) shows the runtime topology the
repositories must serve. Every box in it is built by exactly one repository from 18.3, or adopted
unmodified from upstream.

## 18.3 Recommended split

The owner's recommendation is evaluated against five tests. A separate repository is justified when
at least two of them hold:

- **T1 Different toolchain.** Language, build system or package registry differ, so one CI image
  and one lockfile cannot serve both.
- **T2 Different consumer.** Someone outside the hub team consumes the artefact alone, such as an
  operator who only installs or a skill author who only publishes.
- **T3 Different cadence.** The artefact must be able to ship or roll back without shipping the
  others.
- **T4 Contract already exists.** The boundary is already a versioned contract in the
  specification, so splitting adds no new API.
- **T5 Different trust or review set.** Different reviewers or a different security profile, such
  as gateway policies that the security reviewer must approve.

| Repository | Contents | T1 | T2 | T3 | T4 | T5 | Verdict |
|---|---|:-:|:-:|:-:|:-:|:-:|---|
| `kumoren` | specification, ADRs, Helm chart, Compose bundle, preflight/postflight packaging, compatibility matrix, release notes | yes (Helm, YAML) | yes (operators) | yes | yes (chart values) | — | keep, owner of the distribution |
| `kumoren-hub` | Gleam/OTP hub: Runtime API, Gateway API, public API with OpenAPI, parameterized SQL and migrations, Oban workers, executors (`kubernetes`, `local`), registry, `Authorizer` | yes (Gleam, Mix for FFI) | — | yes | yes (all three APIs) | yes | keep |
| `kumoren-ui` | Vue 3 + Nuxt + Pinia SPA in TypeScript with Nuxt UI; generated API client; end-to-end browser tests | yes (pnpm, Node) | — | yes | yes (public API) | — | keep, decided by owner |
| `kumoren-runtime` | Kumoren Engine on Gleam/OTP: Runtime API client, checkpoint and snapshot handling, bundle installer, the `agent` container image definition | yes (Gleam) | — | yes | yes (Runtime API v1) | yes (runs in the agent pod) | keep |
| `kumoren-mcp` | agentgateway configuration templates, authorization policies, the Gateway API client config, conformance tests against agentgateway versions, optional MCP server adapters written by us | partly (YAML, policy tests) | yes (security reviewers) | yes (agentgateway upgrades) | yes (Gateway API `/internal/v1`) | yes | keep, narrow scope (18.3.5) |
| `kumoren-skills` | skill package format schema copy, `kumoren-skill` CLI (lint, pack, sign, publish to the hub registry API), non-executable reference skill packages, eval harness for skill authors | yes (Python CLI) | yes (skill authors) | yes | yes (skill package format, registry API) | — | keep, tools only (18.4) |

### 18.3.1 `kumoren` — distribution and documentation

This repository is the product as an operator sees it, in the same way as the GitLab Helm chart is
separate from the GitLab application. It holds:

- `docs/` (this specification and the ADRs);
- `charts/kumoren` (the Helm chart) and `compose/` (the single-host bundle,
  [12-installation.md](12-installation.md));
- `compatibility.yaml`, the machine-readable matrix (18.6), and its rendered table in the docs;
- the preflight and postflight check packaging. The check logic lives in `kumoren-hub` because
  postflight runs in-cluster with hub code. The CLI wrapper and the check catalogue are built here.

It contains no application code. Its CI renders the chart for every row of the matrix and installs
the newest row on a throwaway cluster (18.8).

### 18.3.2 `kumoren-hub` — control plane

One Gleam application with a thin Elixir bridge, one OTP release. It is the **only** writer to the Kumoren PostgreSQL database
([ADR-0004](../adr/0004-state-in-postgres.md)) and the source of truth for three contracts: the
Runtime API (`/v1`), the Gateway API (`/internal/v1`) and the public/admin API (`/api/v1`) with its
OpenAPI document. It also owns the JSON Schemas of `kumoren.dev/job/v1` and of the skill package
manifest, because the hub enforces both at submit and publish time. The executors stay modules of the
hub release ([ADR-0013](../adr/0013-control-and-compute-planes.md)). They are not separate
repositories, because they share the hub's transaction with the job/checkpoint join
([ADR-0027](../adr/0027-job-checkpoint-join-one-database.md)).

Gleam decides; the hub's Elixir bridge owns the §11.7 `Ecto.Multi` transaction. Commit domain
changes, durable outbox and `Oban.insert` together on one connection or roll all of them
back. Hindsight uses a separate database. An Elixir `Oban.Worker`
passes `Dynamic` to Gleam; decode to `Result` before dispatch. Bound retries and
fence domain transitions by operation, state and epoch. Redelivery never restores a
consumed `once`. See [dependency versions](gleam-probe.md) and [bridge tests](oban-probe.md).

The hub release no longer serves HTML views. It serves the static UI bundle by default
(`ui.serve: hub`, 18.5.3) and otherwise exposes APIs only.

### 18.3.3 `kumoren-ui` — browser SPA

A Nuxt application built with server-side rendering off (`ssr: false`) into static files, using
Vue 3, Pinia for client state and Nuxt UI for components, all in TypeScript. It talks only to the
public API `/api/v1` and to the hub's SSE stream for token streams and live updates. It never
calls the Runtime API, the Gateway API, the model gateway or the MCP gateway. Authentication is the
hub's OIDC session cookie (short session, [05-identity-and-security.md](05-identity-and-security.md)).
The SPA keeps no tokens in `localStorage`.

The UI must satisfy the UI acceptance suite: diff view,
500 rows, 5,000 log lines, token stream, SSE reconnect that restores state without
re-sending an approval. These are now UI acceptance tests in this repository. The hub-side half
(pod watch, OIDC, memory budget) stays in `kumoren-hub`.

### 18.3.4 `kumoren-runtime` — Kumoren Engine

This repository builds the sole Engine from v1 as a separate Gleam/BEAM OTP release.
No Python adapter, fork, alternate loop, external hooks or plugins, or self-update.
The model chooses strategy and working context; full results live separately under
hub ACLs. Immutable audit, approvals, budget and checkpoints remain platform-owned.
Use only the explicitly selected model; switches require a request, with no default.
The `agent` image and the `terminal` container image are built here together because
their file boundary ([ADR-0025](../adr/0025-terminal-file-boundary.md)) is coupled
to workspace handling. Skills are data, never executable setup or runtime code.

### 18.3.5 `kumoren-mcp` — gateway integration, not MCP servers

The scope is narrow on purpose. This repository holds:

- agentgateway configuration templates rendered by the chart;
- the policies that bind every MCP call to a turn token and to `mutations:authorize`
  ([09-registry-skills-mcp.md](09-registry-skills-mcp.md#99-mcp-call-authorization-through-agentgateway));
- a conformance suite that runs each supported agentgateway version against a stub hub that speaks
  Gateway API R and R−1;
- the Gleam policy proxy, sole model caller of `usage:reserve` and `usage:settle` (§10).
  Platform owns both builds. CI and install verify both digests and reject a hook substitute.
  Engine and jobs reach only the proxy; only its identity reaches the private transport;
  only transport reaches provider endpoints with provider keys. Test both bypasses, failed
  reserve (zero sends), broken stream (one maximum) and duplicate settlement (zero delta).

It does **not** hold third-party MCP servers. Those are registered in the hub registry by
reference, as their upstream image or package. MCP servers that Kumoren itself writes, such as the
compute MCP server, live in `kumoren-hub` if they share hub code and in this repository only if
they are standalone.

## 18.4 Skills: a repository of tools versus a separate Skills Hub service

The owner listed "Skills Hub" as a possible separate part. Two readings exist, and they lead to
different answers.

| Criterion | A. `kumoren-skills` repository (tools, checks, reference packages); registry stays in the hub | B. Separate Skills Hub service with its own database and API |
|---|---|---|
| New runtime service | none | one more deployment, database schema, backup, upgrade, health checks |
| Agreement with ADRs | follows [ADR-0016](../adr/0016-registry-in-hub-postgres.md) and [ADR-0004](../adr/0004-state-in-postgres.md) | contradicts both. Registry, assignment and labels move out of the hub database |
| Bundle resolution | one transaction: profile → versions → labels → `bundle_digest` | a cross-service call during `turns:next`. The hub must cache it or fail when Skills Hub is down |
| Assignment and access (who may use which skill) | `Authorizer` evaluates against local rows | either duplicated ACLs or a synchronous call per resolution |
| Audit and rollback of a `default` label | same audit log, same epoch-checked mutation ([ADR-0026](../adr/0026-hub-leadership-sessions-epoch.md)) | two audit logs and two leaders. Rollback needs a distributed step |
| Backup and restore | one PostgreSQL restore point ([ADR-0029](../adr/0029-backup-and-restore-topology.md)) | two restore points that must be consistent |
| Who benefits | skill authors get a CLI and templates without touching hub code | a public skill marketplace, which is out of v1 scope |
| Independent release | the CLI and reference packages release on their own cadence | the service releases on its own, but every release is a skew risk with the hub |

**Decision: A.** The registry, assignment, labels, signing verification and eval gate records stay in
the hub. `kumoren-skills` is a repository of tools that talk to the hub registry API, with reference
packages and an eval harness. Option B would add a mandatory service, which the brief forbids. It
would also reverse ADR-0016 without new evidence. Reconsider B only if an external marketplace
shared by several Kumoren installations becomes a requirement. Even then, it would be an optional
upstream source that the hub imports from, like the OCI mirror in
[09-registry-skills-mcp.md](09-registry-skills-mcp.md#91-building-blocks-and-provenance), and not a
replacement for the hub registry.

## 18.5 Separate UI: consequences of the owner decision

### 18.5.1 Comparison

| Concern | LiveView inside the hub (cancelled) | `kumoren-ui` SPA (decided) |
|---|---|---|
| State | server-side per session, held in hub memory | in the browser (Pinia); the hub is stateless towards the UI except for subscriptions |
| Failover of a hub replica | the LiveView process dies and the client remounts | the client reconnects to SSE and re-fetches by cursor; an approval is never re-sent, because the client reads the durable decision by ID and request version |
| Contract | internal, untyped | public OpenAPI `/api/v1`. The UI is the first consumer and proves the API is complete for automation |
| Release | coupled to the hub | independent within the N/N−1 window |
| Hiring and component ecosystem | narrow | broad: Vue/Nuxt, Nuxt UI |
| Cost | none extra | a second toolchain, a generated client, CORS/CSP configuration, an API surface that must be complete |

### 18.5.2 Rules that follow

- Every screen in [02-roles-and-journeys.md](02-roles-and-journeys.md) must be implementable with
  `/api/v1` and the documented SSE topics only. A screen that needs a private endpoint is a defect in
  the public API, not a reason for a private route.
- The UI must not contain authorization logic. It may hide controls based on a capability list
  returned by the hub (`GET /api/v1/session` → `permissions`, [chapter 17](17-web-ui.md)), but the hub must still deny every call.
- Types for the UI are generated from the OpenAPI document of the pinned hub version with
  openapi-typescript. Hand-written request types are not allowed.

### 18.5.3 Serving the SPA

[ADR-0036](../adr/0036-web-ui-vue-nuxt-pinia.md) fixes delivery: UI and hub always share one origin,
and by default the hub serves the static assets. With a separate repository, the hub image must not
embed a UI build, because that would couple their releases again. The chart therefore adds the
pinned `kumoren-ui` image as an init container of the hub pod. It copies the bundle into a shared
`emptyDir`, and the hub serves the bundle from there (`ui.serve: hub`, default). One hub release
serves one bundle generation: the init container copies only the bundle pinned to that hub digest,
and a rolling hub R/R−1 pair keeps the R−1 bundle with R−1 until both UI generations have moved.
The signed UI bundle includes a digest-bound CSP hash manifest. Verify it before serving and
switch it with the assets; mixed hashes or missing manifests fail closed, including rollback.
Test R−1 UI assets against hub R and both bundles after rollback; a mismatched init copy fails the
release. The alternative is
a separate static container behind the same ingress host (`ui.serve: separate`). Neither option adds
a mandatory deployment, and the UI version is changed by changing one image pin.

## 18.6 Data boundaries

One rule: **data is owned by the process that writes it, and only `kumoren-hub` writes to
PostgreSQL.** The other repositories hold no schema.

| Data | Owner repository | Store | Who else may read | How |
|---|---|---|---|---|
| Users, groups cache, sessions, roles, grants, offline grants | `kumoren-hub` | PostgreSQL | UI | `/api/v1` |
| Agents, agent profiles, tool profiles, skills, MCP server entries, labels, signatures, eval results (registry) | `kumoren-hub` | PostgreSQL | UI, `kumoren-skills` CLI | `/api/v1/registry/*` |
| Skill bundle objects | `kumoren-hub` (manifest and digest) | S3 | runtime | ACL-checked, digest-verified hub stream via `GET /v1/agents/{agent_id}/bundle` |
| Turns, events, checkpoints, approvals, operation keys, delegation chain records, audit | `kumoren-hub` | PostgreSQL | UI (filtered), gateways append audit | `/api/v1`, `/internal/v1/audit:append` |
| Jobs and Oban queues | `kumoren-hub` | PostgreSQL (same database, [ADR-0027](../adr/0027-job-checkpoint-join-one-database.md)) | — | — |
| Quota reservations and settlements | `kumoren-hub` | PostgreSQL | `kumoren-mcp` Gleam policy proxy only; reject LiteLLM transport identity and direct engine calls | `/internal/v1/usage:*` |
| Snapshot manifests | `kumoren-hub` | PostgreSQL | runtime | `snapshots:begin`/`commit` |
| Snapshot archives (`home`, `work`) | `kumoren-hub` only | S3 | Engine (filtered restore only) | hub-mediated uploads and signed filtered views |
| `KUMOREN_HOME=/home/agent/.kumoren` and workspace during a wake | `kumoren-runtime` | pod volumes | personal work only for `terminal`; no team/service shell or shared scratch per [ADR-0025](../adr/0025-terminal-file-boundary.md) | — |
| Memory banks (`u:`, `ta:`, `t:`, `o:`, `o-pages`) | `kumoren-hub` through the memory layer | hub metadata and separate Hindsight database per [08-memory-and-knowledge.md](08-memory-and-knowledge.md) | agents via memory API | turn token |
| Gateway configuration | `kumoren-mcp` (templates) and hub (values) | ConfigMap rendered by the chart | gateways | — |
| UI preferences (theme, column widths) | `kumoren-ui` | browser storage, non-sensitive only | — | — |
| Compatibility matrix | `kumoren` | `compatibility.yaml` in git | every CI | raw file at a tag |

Consequences:

- The hub alone speaks S3. Restrict restore, purge and installation probe roles per
  [chapter 11](11-company-infrastructure.md); neither credentials nor direct URLs
  reach the pod. Verify originals inside the hub; bind a signed filtered view to source
  manifest digest, generation, exclusions and output digests. Recheck ACLs even on
  existing handles before release, deny unknown and audit exclusions. Never send originals.
- Trusted `config.yaml` is mounted read-only. Local SQLite `state.db` is disposable;
  neither is supplied by a snapshot or used for checkpoint recovery.
- The model gateway runs LiteLLM **without its own database**. Spend is settled into the hub.
  LiteLLM virtual keys, which require a database, are not used.
- The MCP gateway keeps no state beyond caches of JWKS and revocations.
- A repository that needs new persistent data must get it through a hub API. It must not create a
  schema of its own.

## 18.7 Contracts between repositories

| Contract | Producer (source of truth) | Consumers | Format and location | Version rule | Compatibility check |
|---|---|---|---|---|---|
| Runtime API | `kumoren-hub` | `kumoren-runtime` | `/v1`, header `Kumoren-Protocol: 1.minor`, schema in `kumoren-hub/contracts/runtime/` | additive within major ([04-planes-and-contracts.md](04-planes-and-contracts.md#410-versioning-and-compatibility)) | runtime CI runs its contract suite against hub R and R−1 images; hub CI runs the recorded runtime R and R−1 suites |
| Gateway API | `kumoren-hub` | `kumoren-mcp` (agentgateway policies, Gleam policy proxy) | `/internal/v1`, schema in `kumoren-hub/contracts/gateway/` | additive | gateway conformance against hub R and R−1 |
| Public API | `kumoren-hub` | `kumoren-ui`, `kumoren-skills` CLI, company automation | OpenAPI 3.1 at `kumoren-hub/contracts/openapi.yaml`, published as a release asset | additive within v1; no removal within v1; see 18.7.1 | oasdiff breaking-change gate on every hub merge request |
| Job spec | `kumoren-hub` | executors (same repo), `kumoren-runtime` (submits through checkpoints) | JSON Schema `kumoren.dev/job/v1` | additive, strict at submit | runtime CI validates sample specs against the schema of hub R and R−1 |
| Skill package format | `kumoren-hub` (validator at publish) | `kumoren-skills` CLI, `kumoren-runtime` (installer) | JSON Schema of the manifest + `SKILL.md` layout ([09-registry-skills-mcp.md](09-registry-skills-mcp.md#922-skill-payload)) | `formatVersion` integer, the hub accepts current and previous | CLI CI packs every reference skill and publishes to hub R and R−1 |
| Chart values | `kumoren` | operators | `values.schema.json` | deprecated keys warn for one release, then fail preflight | chart CI renders old values files |

### 18.7.1 The N/N−1 rule
For every predecessor gate apply the signed bootstrap and release-history rules in [chapter 16](16-acceptance-and-release.md).

- **Hub at release R** must serve runtime R and R−1, gateways R and R−1, UI R and R−1, and skill CLI
  R and R−1. This allows a rolling upgrade in which the hub goes first and sleeping agents wake with
  the old runtime until their pod image changes.
- **Bootstrap.** For missing R−1 slots use [§16.4.1](16-acceptance-and-release.md#1641-versioning),
  including the first patch. For 1.0.0 add synthetic R+1 skew and `rollback_to: none`;
  the private fixture is not a production rollback target.
- **Consumers at R** must work against hub R. They may use a feature added in R only if the hub
  advertised it in `features` (runtime) or `GET /api/v1/meta` → `features` (UI, CLI). This makes a
  consumer R safe against hub R−1 during a hub rollback.
- **Public API:** never remove or break a v1 operation or field within v1. Announce deprecation
  with `Deprecation`; set `Sunset` only for an ADR-approved retirement. Serve v1 alongside v2
  for at least R and R+1 starting with v2 launch and notice in R; retire v1 no earlier than R+2
  and only after supported clients have migrated. [17.4](17-web-ui.md) defines asset verification.
- Other versioned wire contracts require notice in R and a new major by ADR no earlier than R+2.
- **Order of upgrade**: hub, then gateways, then UI, then runtime as pods wake. **Order of
  rollback**: the reverse, and only to a version allowed by the matrix.

R refers to a **distribution release** of `kumoren` (18.8), not to the semver of one component.
Each component keeps its own semver. The matrix maps the two.

### 18.7.2 Contract schema distribution

Schemas live once, in `kumoren-hub/contracts/`, as the Kubernetes staging directories do for
client libraries. A hub release publishes them as a versioned archive with a digest. Consumers pin
the archive version in their lockfile and regenerate code from it. Copying a schema by hand into
another repository is a CI failure: each consumer CI checks the digest of its vendored schema
against the pinned release asset.

### 18.7.3 Changes that cross repositories

A feature that touches several repositories lands in this order:

1. ADR or chapter update in `kumoren` when the contract changes in meaning.
2. Additive contract change and server implementation in `kumoren-hub` behind a `features` flag.
3. Consumer changes in UI, runtime, gateway or skills that check the flag.
4. A matrix row in `kumoren` that pins the new versions together.

No step requires merging two repositories at the same moment. A change that cannot be split this
way is a signal that the boundary is wrong (see 18.11).

## 18.8 Independent release, rollback and the release train

### 18.8.1 Component releases

Each repository tags semver releases on its own and publishes signed artefacts with cosign:

| Repository | Artefact | Registry |
|---|---|---|
| `kumoren-hub` | OCI image `kumoren-hub`, contracts archive, OpenAPI document | OCI registry, release assets |
| `kumoren-ui` | static bundle archive and OCI image `kumoren-ui` (unprivileged web server + bundle) | OCI registry |
| `kumoren-runtime` | OCI images `kumoren-agent` (Engine OTP release), `kumoren-terminal` | OCI registry |
| `kumoren-mcp` | configuration archive, separately pinned OCI images of Gleam proxy and MIT-core transport | OCI registry |
| `kumoren-skills` | CLI wheel, reference packages | Python index, release assets |
| `kumoren` | Helm chart (OCI), Compose bundle, `compatibility.yaml` | OCI registry, release assets |

### 18.8.2 Release train

The distribution `kumoren` releases on a fixed train, every four weeks, as `1.N.0`, with patch
releases `1.N.p` in between. Each train release pins exactly one version of each component. Rules:

- A component version boards the train only if its CI passed against the other pinned versions
  (the "train candidate" job in `kumoren`).
- A component may release more often than the train. Operators receive it only through a
  distribution patch release, which keeps support to tested combinations.
- A security fix in any component produces a distribution patch release within the train window.
  The patch release changes only that component's pin.

### 18.8.3 Compatibility matrix

`compatibility.yaml` in `kumoren` is the source of truth. The documentation renders it as a table,
as GitLab publishes its chart-to-application mapping. Shape:

```yaml
distribution: 1.4.0
components:
  kumoren-hub: 1.4.2
  kumoren-ui: 1.4.0
  kumoren-runtime: 1.3.5   # R−1 runtime is allowed while pods roll
  kumoren-mcp: 1.4.1
  kumoren-skills: 1.4.0
upstream:
  agentgateway: "pinned by kumoren-mcp 1.4.1"
  model_policy_proxy: "pinned by kumoren-mcp 1.4.1"
  litellm: "pinned by kumoren-mcp 1.4.1"
  postgresql: ">=16 <18"
  kubernetes: ">=1.30"
protocols:
  runtime: ["1.3", "1.4"]
  gateway: ["1.3", "1.4"]
  public_api: v1
  job_spec: kumoren.dev/job/v1
  skill_format: [2, 3]
  snapshot_format: {read: [3, 4], write: 4}  # illustrative; compare both pinned readers
rollback_to: 1.3.x          # only after the full compatibility proof below
```

`rollback_to` is binding for every component. Apply the §13.4.1 barrier and verify all
retained formats and possible new writes against the target readers **before** changing pins.
Write a new snapshot on R, roll back runtime to R−1 and wake from that exact generation;
verify both digests and filtered recovery. If R writes format 5 and R−1 reads only through
4, reject reversal before touching pods. Unknown or incompatible evidence requires
`rollback_to: none` and coordinated recovery with a compatible reader
([13-operations-and-recovery.md](13-operations-and-recovery.md)).

### 18.8.4 Rollback per repository

| Component | Rollback action | Constraint |
|---|---|---|
| UI | redeploy previous bundle image | none beyond N/N−1; UI holds no data |
| Runtime | change the pinned agent image; drain current turns or checkpoint them; only then let new wakes use the rollback image | the snapshot format must be readable by R−1. The manifest carries a format version, and R−1 refuses newer formats with `snapshot_format_unsupported` rather than corrupting state |
| Gateways | redeploy previous configuration and image | Gateway API R−1 is still served |
| Skills CLI | install previous version | registry rows are unaffected |
| Hub | Helm rollback to previous chart | only if `rollback_to` allows; migrations follow expand/contract, so destructive steps run one release after the code stops using the old shape |
| Distribution | Helm rollback to previous `1.N` | combination of the above in reverse upgrade order |

The pilot cutover from the team's existing self-built hub ([15-pilot-and-rollout.md](15-pilot-and-rollout.md),
diagram [diagrams/pilot-cutover.png](diagrams/pilot-cutover.png)) uses the distribution version
pinned at the rehearsal. The cutover window must not change any component. A component release that
lands during the freeze waits for the next train.

## 18.9 CI per repository

Every repository runs on merge requests and on tags. Common jobs: licence scan, SBOM, secret scan,
signed tags, reproducible image builds and cosign signing on tags. Repository-specific jobs:

| Repository | Required jobs on merge request | Required jobs on tag |
|---|---|---|
| `kumoren` | markdown link check (internal anchors and URLs), forbidden-names check, word-count check per chapter, chart lint and template for every matrix row, `values.schema.json` validation of sample values, Compose config check | full install of the chart on a disposable cluster with fake model endpoint and fake IdP, postflight green; publish chart and Compose bundle |
| `kumoren-hub` | Gleam and bridge compile with warnings as errors, unit and property tests, atomic enqueue/rollback and domain fencing tests, Ecto SQL migration up/down test against PostgreSQL, oasdiff against the last released OpenAPI (breaking change fails), contract tests replaying recorded runtime and gateway R−1 traffic, Dialyzer | build image, publish contracts archive and OpenAPI document |
| `kumoren-ui` | typecheck, lint, unit tests, client regenerated from pinned OpenAPI and diff-free, Playwright end-to-end tests against hub R and R−1 images (diff view, 500 rows, 5,000 log lines, token stream, reconnect without re-sending an approval), accessibility checks | build bundle and image |
| `kumoren-runtime` | Gleam compile with warnings as errors, unit and eval tests, contract suite against hub R and R−1, snapshot round-trip with R−1 reader, filtered restore and cache-loss replay tests | build `agent` and `terminal` images |
| `kumoren-mcp` | policy unit tests, conformance against each supported agentgateway version and hub R and R−1, Gleam policy proxy tests against the pinned LiteLLM version (MIT core only; the enterprise directory must not be imported) | publish configuration archive and both images |
| `kumoren-skills` | CLI tests, pack and sign every reference package, publish to a hub R and R−1 test instance, eval harness smoke run with fake model endpoint | publish CLI and reference packages |

Cross-repository jobs live in `kumoren`. The nightly "train candidate" job installs the newest tag of
every component and tests hub R with R−1 runtime, MCP gateway, model policy proxy, UI and
skill CLI individually and together; also test R consumers against R−1 hub on rollback with
new features gated off. Inject a previous-gateway-only incompatibility: the train must fail.
It runs the end-to-end acceptance of
[16-acceptance-and-release.md](16-acceptance-and-release.md). A red nightly blocks the train. It does
not block component merges.

## 18.10 Licences

All six repositories are Apache-2.0 with a `NOTICE` file, per
[ADR-0021](../adr/0021-fully-open-source.md). No repository may contain code under a licence that
would restrict the whole distribution. Rules:

[§3.2 and §3.5](03-components.md#35-licence-policy-and-supply-chain) are the sole inventory
and licence policy, including PostgreSQL and unresolved distribution exceptions. Each repository
checks its actual pins against them; the distribution also checks transitives, base layers, tools,
model files and offline media. A reference, planned exception or external installation does not
permit bundling. Unknown or disallowed material blocks shipment until removed or explicitly
resolved under §3.5. DCO sign-off applies in every repository.

## 18.11 When the split is wrong

The Grafana repository keeps backend, frontend and many plugins together and releases them as one
product. That works because one team changes UI and backend in the same change, and one version
number is the contract. Kumoren would merge repositories back, in the direction of Grafana, if any
of these signals persist for two consecutive trains:

- more than a third of the features need simultaneous merge requests in `kumoren-hub` and
  `kumoren-ui` that cannot be ordered as in 18.7.3;
- the R−1 compatibility code in the hub costs more review time than the features themselves;
- `kumoren-mcp` or `kumoren-skills` has fewer than one change per train, and its CI breaks only
  because of drift. Folding it into `kumoren-hub` or `kumoren` is then cheaper.

The reverse signal is a candidate for another split: a directory with its own toolchain, its own
consumer and an existing contract (18.3, T1–T5). A Kumoren MCP server that grows into a product
would qualify. An executor would not, because it shares the hub transaction.

The initial cost is honest. The split brings six CI configurations, a contract archive, a matrix and
a nightly cross-repository job. That cost is paid once in setup. The alternative, one repository with
Gleam, bridge Elixir, TypeScript, Python, Helm and policies, would need the same matrix anyway as soon as an
operator runs an old agent image against a new hub. Sleeping agents make skew unavoidable, so
the N/N−1 machinery is needed in both layouts.

## 18.12 Repository bootstrap order

This is dependency order only. Follow [§16.2.1](16-acceptance-and-release.md#1621-build-order-compare-two-atlas-runs)
for product increments. Hub contracts include the §4 process registry, §5 schedule variants,
§19 Planner and Workspace commands and separate probe/disclosure permissions. Exercise old
readers against new variants: suppress unsupported actions or refuse them, never interpret a
card as a job or grant access by default. Block activation until all enforcing peers support the
required fences. Rollback keeps holds, receipts, original keys and the independent denial head.

1. `kumoren` exists and holds this specification.
2. `kumoren-hub`, with `contracts/` and the OpenAPI document as the first merge, before any
   consumer.
3. `kumoren-runtime` and `kumoren-ui` in parallel, each against a pinned contracts archive.
4. `kumoren-mcp` once the Gateway API endpoints in
   [04-planes-and-contracts.md](04-planes-and-contracts.md#48-gateway-api-and-turn-token) are
   implemented.
5. `kumoren-skills` once the registry API is implemented.
6. The first distribution release `1.0.0` pins all five.

Repositories are created by the owner. This chapter only defines them.

## 18.13 Acceptance

- Each of the six repositories has a README that states its scope (18.3), its owned data (18.6) and
  its contracts (18.7), and none of them holds a database schema except `kumoren-hub`.
- `kumoren-hub` CI fails on a breaking OpenAPI change detected by oasdiff.
- `kumoren-ui` contains no hand-written API request types. Regenerating from the pinned OpenAPI
  produces no diff.
- Runtime R−1 and gateways R−1 pass their contract suites against hub R in the nightly job.
- `compatibility.yaml` validates against its schema, and every distribution release has
  `rollback_to` set.
- A rollback drill of each component per 18.8.4 succeeds on the staging stand: UI, runtime, gateway
  and hub (within `rollback_to`), with running turns either finishing or pausing at a checkpoint and
  no lost approval.
- The skill CLI publishes a reference package to hub R and R−1. No separate Skills Hub deployment
  exists in the chart.
- Licence allow-list checks pass in all repositories. Nuxt UI Pro, Oban Pro and LiteLLM
  `enterprise/` are absent from all lockfiles.
- No repository contains an external agent runtime or a fork of agentgateway or LiteLLM. Checked by the pin check jobs.
- The chart adds no mandatory deployment compared with the single-repository plan. The UI is served
  same-origin by default.

## 18.14 Decision records

- [ADR-0037](../adr/0037-repository-boundaries.md) — repository boundaries, N/N−1 contracts,
  release train (created here).
- [ADR-0036](../adr/0036-web-ui-vue-nuxt-pinia.md) — UI as a separate SPA (owner decision; this
  chapter refines only how the bundle reaches the hub pod).
- [ADR-0004](../adr/0004-state-in-postgres.md) — hub and Oban in one PostgreSQL database (basis of 18.6).
- [ADR-0013](../adr/0013-control-and-compute-planes.md) — executors stay hub modules.
- [ADR-0016](../adr/0016-registry-in-hub-postgres.md) — registry in the hub (basis of 18.4).
- [ADR-0018](../adr/0018-hub-and-ui-elixir-liveview.md) — hub on Gleam/BEAM (accepted); UI part
  superseded by ADR-0036.
- [ADR-0021](../adr/0021-fully-open-source.md) — licences.
- [ADR-0025](../adr/0025-terminal-file-boundary.md), [ADR-0026](../adr/0026-hub-leadership-sessions-epoch.md),
  [ADR-0027](../adr/0027-job-checkpoint-join-one-database.md), [ADR-0029](../adr/0029-backup-and-restore-topology.md),
  [ADR-0035](../adr/0035-provenance-modes.md).
