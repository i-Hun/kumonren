# Kumoren specification

Status: draft for review, 20 December 2026. Nothing is implemented yet.

This index routes readers to the owning contracts. [Architecture](../architecture.md)
explains the design; [ADRs](../adr/README.md) record decisions and alternatives.

Kumoren gives every employee of a company a personal AI agent with memory, and
teams shared agents, on the company's own infrastructure. Hub and Kumoren Engine use
Gleam on BEAM/OTP from v1. Hermes is a functional reference only.

Kumoren is **fully open source** (Apache-2.0): any company installs and runs it
itself, for free, without us ([ADR-0021](../adr/0021-fully-open-source.md)).
Target: about 1,000 users per installation on a Kubernetes cluster; the same
code on one machine for pilots.

---

## Read by scenario

Start at [the Atlas comparison and build order](16-acceptance-and-release.md#1621-build-order-compare-two-atlas-runs).
The [probe ledger](upstream-boundaries.md#5-local-turn-probes--evidence-not-release-tests) is not release evidence.
G0 is unsigned. §16.3 alone selects delivery tests; §3.2.1 owns provenance and §18 owns version skew.

| Start here | Follow the contract | Verify |
|---|---|---|
| [Open a session](02-roles-and-journeys.md) | [identity](05-identity-and-security.md), [Engine](06-hermes-lifecycle.md), [protocol](04-planes-and-contracts.md) | [turn recovery](16-acceptance-and-release.md) |
| [Schedule and coordinate work](19-workspace.md) | [delegation, Team board and private Planner](07-team-agents-and-tasks.md), [UI](17-web-ui.md) | [Atlas cases WS-01–12](19-workspace.md) |
| [Reuse a lesson](08-memory-and-knowledge.md) | [skills and tools](09-registry-skills-mcp.md) | [revocation](16-acceptance-and-release.md) |
| [Run a job](10-models-and-compute.md) | [storage permissions](11-company-infrastructure.md) | [capacity](14-performance-and-quality.md), [failure tests](16-acceptance-and-release.md) |
| [Replace an adapter](../adr/0038-module-contracts.md) | [component map](03-components.md), [versioning](18-repositories.md) | [compatibility gates](16-acceptance-and-release.md) |
| [Install](12-installation.md) | [operate and restore](13-operations-and-recovery.md) | [pilot](15-pilot-and-rollout.md), [release](16-acceptance-and-release.md) |

**Requirements** follow [scope and normative language](01-scope.md). The owning chapter
specifies each wire or data contract. Update it there, not in this index. **Evidence** in
[upstream checks](upstream-boundaries.md), [Gleam](gleam-probe.md) and [Oban](oban-probe.md)
is limited to the named versions and cases. Candidates, open items and projected capacity
are hypotheses, not measured guarantees. Acceptance tests are obligations, not results.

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

[Component provenance, licences and alternatives](03-components.md) are maintained in one
place. See [stack comparison](../references.md#3-hub-and-ui-stack-candidates) and
[backend choice](../adr/0018-hub-and-ui-elixir-liveview.md).

## 2. Layers, boundaries and contracts

[Module ownership](../adr/0038-module-contracts.md) governs in-process boundaries.
[Contract inventory](04-planes-and-contracts.md#43-contract-inventory) owns cross-process
protocols, including the runtime API. See [events and UI](17-web-ui.md) for browser delivery.

## 3. Company infrastructure

[Infrastructure](11-company-infrastructure.md) defines customer dependencies, alternatives
and permissions. [Installation](12-installation.md) separates external prerequisites from
post-provision checks for bundled services.

## 4. Rollout in a company

Follow [pilot and rollback](15-pilot-and-rollout.md), [recovery](13-operations-and-recovery.md)
and the [signed release matrix](18-repositories.md).

## 5. Build or adopt

Use the [provenance table](03-components.md#32-full-provenance-table),
[rejected options](03-components.md#34-considered-and-not-used) and
[reference comparisons](../references.md#2-agent-platforms-registries-and-building-blocks).
[Orca](https://orca.dev/) informs [Workspace](19-workspace.md), not the Team board.


<details>
<summary>Related records and source comparisons</summary>

- Architecture: [personal and team environments](../architecture.md#110-personal-and-team-environments),
  [cluster](../architecture.md#4-install-into-somebody-elses-cluster), [Engine boundary](../architecture.md#6-hub--kumoren-engine-boundary),
  [delegation](../architecture.md#72-what-the-agent-may-do-on-the-humans-behalf-delegation),
  [encryption and backup](../architecture.md#11-data-encryption-backup), [upgrades](../architecture.md#12-upgrades),
  [open questions](../architecture.md#16-open-questions).
- [Reference platforms](../references.md): [mechanisms](../references.md#11-mechanism--kumoren-what-we-take),
  [Databricks](../references.md#12-databricks-architecture-patterns-only),
  [Dictator](../references.md#13-telegram-dictator-wrapping-hermes-safely).
- [Excluded scope](01-scope.md#16-out-of-v1-review-5-cuts), [compatibility](04-planes-and-contracts.md#410-versioning-and-compatibility),
  [database layout](13-operations-and-recovery.md#1362-hub-and-oban-in-one-database).
- ADRs: [0001](../adr/0001-control-plane-and-runtime-boundary.md) · [0003](../adr/0003-two-deployment-modes.md) · [0004](../adr/0004-state-in-postgres.md) · [0005](../adr/0005-access-layer-and-policy-engine.md) · [0006](../adr/0006-mcp-hub.md) · [0007](../adr/0007-model-gateway.md) · [0008](../adr/0008-code-sandbox.md) · [0009](../adr/0009-observability-and-evals.md) · [0011](../adr/0011-install-helm-without-operator.md) · [0013](../adr/0013-control-and-compute-planes.md) · [0014](../adr/0014-agent-runtime-hermes-python.md) · [0015](../adr/0015-reference-platforms.md) · [0016](../adr/0016-registry-in-hub-postgres.md) · [0017](../adr/0017-task-workspace.md) · [0019](../adr/0019-review-items-and-v1-guards.md) · [0020](../adr/0020-memory-layer.md) · [0030](../adr/0030-model-endpoints-gateway-no-default.md) · [0036](../adr/0036-web-ui-vue-nuxt-pinia.md)

</details>

## 6. Decisions

[Chapter 1](01-scope.md) records the settled scope. The eleven entries below explain the choices; the linked contracts govern.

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