# 1. Purpose, glossary and v1 boundaries

Surfaces: [§19.1](19-workspace.md#191-product-boundaries-and-provenance); modules: [ADR-0038](../adr/0038-module-contracts.md). Contradicting §1.5–1.7 is a defect.

## 1.1 What Kumoren is

Apache-2.0 platform: personal and team agents on company infrastructure; hub and Kumoren Engine are separate Gleam/OTP releases. ~1,000 employees on Kubernetes, or one machine ([ADR-0003](../adr/0003-two-deployment-modes.md)); self-run without vendors ([ADR-0021](../adr/0021-fully-open-source.md)); hub, agent pods and compute separate ([ADR-0001](../adr/0001-control-plane-and-runtime-boundary.md), [ADR-0013](../adr/0013-control-and-compute-planes.md)).

### 1.1.1 Three scenarios v1 must serve

Employee: personal agent, explicit model, memory, approvals, export/delete. Team: team agent, steward-approved knowledge, board. Operator: checked install, upgrade, backup, restore drill, quotas, audit.

### 1.1.2 Building blocks named in this chapter

[Chapter 3](03-components.md#32-full-provenance-table), [ADR-0035](../adr/0035-provenance-modes.md).

### 1.1.3 Pilot

Owner's ML team (~10), Mattermost ([§15](15-pilot-and-rollout.md)).

## 1.2 Principles (binding)

1. Apache-2.0, DCO, no paid tier.
2. No mandatory closed service; no telemetry; update checks off.
3. One engine; no adapters, plugins, forks, self-update ([ADR-0014](../adr/0014-agent-runtime-hermes-python.md)).
4. Hub `Authorizer` decides; gateways enforce live decisions.
5. Durable waits checkpoint and release slots (§10.14).
6. Revocation stops background work ([§5](05-identity-and-security.md)).
7. No default model, silent fallback, automatic memory promotion or hidden widening.
8. Every borrowed part declares provenance.

## 1.3 Glossary

New terms are added here via the integrator. hub; agent pod; `agent`/`terminal` containers ([§6](06-hermes-lifecycle.md)); `kumoren-runtime`; compute plane; executor (`kubernetes`, `local`); job (`kumoren.dev/job/v1`); turn; turn token ([§5.4.4](05-identity-and-security.md#544-authority-lifetimes)); checkpoint (`pending_approval`, `pending_job`, `pending_call`); wake/sleep; snapshot (`home`, `work`); restore view; bank (`u:`, `ta:`, `t:`, `o:`, `o-pages`); steward; proposal; approval card; offline grant; background start check; delegation chain (depth ≤ 2); epoch; operation key; `Authorizer`; model endpoint; model gateway; MCP gateway; vault; registry; task workspace; preflight/postflight; quota reservation/settlement ([§10.7](10-models-and-compute.md#107-reservation-and-settlement)).

## 1.4 Owner decisions of 20 December 2026

1. Gleam/OTP hub and Engine ([ADR-0018](../adr/0018-hub-and-ui-elixir-liveview.md), [§3](03-components.md#37-backend-measurements-adr-0018)).
2. ML-team pilot on Mattermost ([§15](15-pilot-and-rollout.md)).
3. Company OIDC; Keycloak optional ([§12](12-installation.md)).
4. One reviewer per team-memory version ([§8](08-memory-and-knowledge.md)).
5. `backup.retention` setting ([§13](13-operations-and-recovery.md)).
6. No SCIM; short sessions and background start check ([§5](05-identity-and-security.md)).
7. Operator-registered models, explicit choice, no default or fallback ([§10](10-models-and-compute.md)).
8. Synchronous delegation to team/service agents; rights intersected; depth ≤ 2; caller pays ([§7](07-team-agents-and-tasks.md)).
9. Vue/Nuxt/Pinia `kumoren-ui` ([ADR-0036](../adr/0036-web-ui-vue-nuxt-pinia.md), [§17](17-web-ui.md)).

## 1.5 In v1

Every release passes **standard**; **offline** only when claimed (IS-04) ([§16.3](16-acceptance-and-release.md)). Hub ([4](04-planes-and-contracts.md)), identity and approvals ([5](05-identity-and-security.md)), Engine ([6](06-hermes-lifecycle.md)), Planner and Workspace ([19](19-workspace.md)), team agents, board, no team shell ([7](07-team-agents-and-tasks.md)), memory ([8](08-memory-and-knowledge.md)), registry ([9](09-registry-skills-mcp.md)), models and jobs ([10](10-models-and-compute.md)), install (Helm, `docker compose`) and operations ([12](12-installation.md), [13](13-operations-and-recovery.md)), observability ([14](14-performance-and-quality.md)).

## 1.6 Out of v1 (review §5 cuts)

Mention only as "later": network runner, second loop, nested teams, GPU sessions, board customisation, snapshot dedup/lazy restore, SCIM, Cedar, DCR, bundled analytics, running Nacos/Multica/Unity Catalog, second IdP, multi-region, multi-active hub, warm pools, per-user encryption, token exchange, more messengers, `slurm`/`ssh` executors, default gVisor, asynchronous delegation ([ADR-0019](../adr/0019-review-items-and-v1-guards.md), [ADR-0017](../adr/0017-task-workspace.md)). **Not cut:** background start check, grant revocation, restore drill, negative tests.

## 1.7 What Kumoren does not do

No hosting, model serving, general workflows, IDE, tracker replacement, injection immunity or revoking what was read.

## 1.8 Status of earlier records

Gleam backend ([ADR-0002](../adr/0002-language-gleam-on-beam.md), [Gleam probe](gleam-probe.md), [Oban probe](oban-probe.md)); ADR-0010, ADR-0012 and LiveView are historical. Rejected platforms: [references.md](../references.md).

## 1.9 How to read this specification

Chapters 2–19; "must" binds, "should" is a default, "may" optional.

## 1.10 Acceptance

Glossary consistent; no §1.6 item required; each decision tested; no default model; negative tests in [§16](16-acceptance-and-release.md); no mandatory vendor.

## 1.11 Decision records

Used: ADR-0001, 0003, 0013, 0014, 0017, 0018, 0019, 0021, 0035, 0036.
