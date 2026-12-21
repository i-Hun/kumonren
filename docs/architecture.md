# Kumoren architecture

Draft, December 2026; unimplemented. Binding: [specification](spec/README.md),
[`docs/adr/`](adr/README.md). Diagram [`architecture.html`](architecture.html) (`architecture.archify.json`), [references](references.md).

![Kumoren modules and boundaries](architecture.svg)

Personal and team agents on company infrastructure; runtime Kumoren Engine (Gleam/OTP);
fully open source ([ADR-0021](adr/0021-fully-open-source.md)). Goals in order: cluster
scale (~1,000 users, idle agents sleep); one machine; enterprise-grade. Only optional modules switch off. Modules [ADR-0038](adr/0038-module-contracts.md),
releases [§18](spec/18-repositories.md), provenance [§3](spec/03-components.md), Planner, Schedules, Workspace, Team board [§19](spec/19-workspace.md).

## 1. System elements

- **Control Plane** (Hub, gateways): authenticates, resolves references, checks policy, reserves cost.
- **Agent runtime**: proposes actions, never grants.
- **Compute Plane**: queued heavy work on scoped inputs, no Hub credentials.

Contracts [§4](spec/04-planes-and-contracts.md); build order [§16.2.1](spec/16-acceptance-and-release.md#1621-build-order-compare-two-atlas-runs).

### 1.10 Personal and team environments

Teams own a record, not a shared login or filesystem; only personal sessions get a terminal
([§6](spec/06-hermes-lifecycle.md), [§17](spec/17-web-ui.md)).

### 1.12 Guards on every turn

§4, [ADR-0018](adr/0018-hub-and-ui-elixir-liveview.md), [§10](spec/10-models-and-compute.md). No external exactly-once: strict revocation
needs receiver enforcement at effect commit. Permission to check a receipt ≠ permission to reveal it.

## 3. Two deployment modes from one code base

Kubernetes for companies, Compose for trials ([ADR-0003](adr/0003-two-deployment-modes.md)).

## 4. Install into somebody else's cluster

[§11](spec/11-company-infrastructure.md), [§12](spec/12-installation.md),
[§16.3](spec/16-acceptance-and-release.md#163-independent-install-scenarios); scale [§14](spec/14-performance-and-quality.md).

## 6. Hub ↔ Kumoren Engine boundary

Engine requests scoped operations; Hub owns checkpoints, grants, results
([ADR-0014](adr/0014-agent-runtime-hermes-python.md), §6, [probes](spec/upstream-boundaries.md)).

## 7. Access layer

### 7.2 What the agent may do on the human's behalf (delegation)

[§5](spec/05-identity-and-security.md), [§7](spec/07-team-agents-and-tasks.md).

### 7.5 Policy engine: OPA vs Cedar vs own

One typed Hub authorizer ([ADR-0005](adr/0005-access-layer-and-policy-engine.md)); tool
enforcement [§9](spec/09-registry-skills-mcp.md).

## 8. Observability

### 8.1 Logs

Diagnostic logs separate from audit and billing ([ADR-0009](adr/0009-observability-and-evals.md), §14).

## 11. Data, encryption, backup

Hindsight: separate database; only scoped Hub roles reach object storage; encryption ≠
read rights. Restore: [§13](spec/13-operations-and-recovery.md).

## 12. Upgrades

[§18](spec/18-repositories.md), [§15](spec/15-pilot-and-rollout.md), [§16](spec/16-acceptance-and-release.md).
A previous binary never rolls back denial history or re-enables an old sender.

## 16. Open questions

Experiments (§3, §14) never bypass a gate.

## 18. Memory layer

Hindsight behind MemoryPort ([ADR-0020](adr/0020-memory-layer.md), [§8](spec/08-memory-and-knowledge.md));
synthetic double only in contract tests; unprovable freshness or isolation withholds recall.
