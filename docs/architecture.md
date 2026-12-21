# Kumoren architecture

Status: design draft, December 2026; nothing is implemented yet. Binding text: the
[specification](spec/README.md). Decisions: [`docs/adr/`](adr/README.md). Diagram:
[`architecture.html`](architecture.html) (source `architecture.archify.json`). Reference platforms:
[references.md](references.md).

![Kumoren modules and boundaries](architecture.svg)

Kumoren gives every employee a personal agent with memory, plus team agents, on the company's own
infrastructure. Its sole runtime is Kumoren Engine (Gleam on BEAM/OTP); fully open source
([ADR-0021](adr/0021-fully-open-source.md)). Goals, in order: scale on a cluster (~1,000 users,
agents sleep when idle); run on one machine; enterprise-grade by construction. Only optional
modules can be switched off. Module rules: [ADR-0038](adr/0038-module-contracts.md). Planner,
Schedules, Workspace and Team board: [§19](spec/19-workspace.md).

## 1. System elements

- **Control Plane** (Hub, gateways): authenticates, resolves references, checks policy, reserves cost.
- **Agent runtime**: proposes actions, never grants.
- **Compute Plane**: queued heavy work on scoped inputs, without Hub credentials.

These are execution roles; [§4](spec/04-planes-and-contracts.md) owns trust zones, wire formats and
failure semantics. Build order: [§16.2.1](spec/16-acceptance-and-release.md#1621-build-order-compare-two-atlas-runs).

### 1.10 Personal and team environments

A team owns a record, not a shared login or filesystem; only personal sessions get a terminal.
See [§6](spec/06-hermes-lifecycle.md), [§19](spec/19-workspace.md), [§17](spec/17-web-ui.md).

### 1.12 Guards on every turn

Transactions, epoch fencing and Oban enqueue: [§4](spec/04-planes-and-contracts.md),
[ADR-0018](adr/0018-hub-and-ui-elixir-liveview.md); reservations: [§10](spec/10-models-and-compute.md).
No external exactly-once guarantee: strict revocation needs receiver enforcement at effect commit.
Permission to check a receipt is separate from permission to reveal it.

## 2. Modules and interfaces

Boundaries: [ADR-0038](adr/0038-module-contracts.md); releases: [§18](spec/18-repositories.md);
provenance: [§3](spec/03-components.md).

## 3. Two deployment modes from one code base

Kubernetes for companies, Compose for trials ([ADR-0003](adr/0003-two-deployment-modes.md)).

## 4. Install into somebody else's cluster

[§11](spec/11-company-infrastructure.md) infrastructure; [§12](spec/12-installation.md)
installation; [§16.3](spec/16-acceptance-and-release.md#163-independent-install-scenarios) acceptance.

## 5. Scale: 1,000 users

Numbers: [§14](spec/14-performance-and-quality.md).

## 6. Hub ↔ Kumoren Engine boundary

The Engine requests scoped operations; the Hub owns checkpoints, grants and results
([ADR-0014](adr/0014-agent-runtime-hermes-python.md), [§6](spec/06-hermes-lifecycle.md),
[probes](spec/upstream-boundaries.md)).

## 7. Access layer

### 7.2 What the agent may do on the human's behalf (delegation)

[§5](spec/05-identity-and-security.md) and [§7](spec/07-team-agents-and-tasks.md).

### 7.5 Policy engine: OPA vs Cedar vs own

One typed Hub authorizer ([ADR-0005](adr/0005-access-layer-and-policy-engine.md)); tool
enforcement: [§9](spec/09-registry-skills-mcp.md).

## 8. Observability

### 8.1 Logs

Diagnostic logs stay separate from audit (§5) and billing (§10); labels per
[§14](spec/14-performance-and-quality.md); [ADR-0009](adr/0009-observability-and-evals.md).

## 11. Data, encryption, backup

Hindsight has a separate database; only scoped Hub roles access object storage; encryption confers
no read rights. Restore and freshness: [§13](spec/13-operations-and-recovery.md).

## 12. Upgrades

[§18](spec/18-repositories.md), [§15](spec/15-pilot-and-rollout.md),
[§16](spec/16-acceptance-and-release.md). Never roll back denial history or re-enable an old sender
because a previous binary starts.

## 16. Open questions

Open experiments are tracked in [§3](spec/03-components.md) and
[§14](spec/14-performance-and-quality.md); none bypasses a gate.

## 18. Memory layer

Hindsight behind MemoryPort, no in-house engine ([ADR-0020](adr/0020-memory-layer.md));
requirements: [§8](spec/08-memory-and-knowledge.md). A synthetic double serves contract tests only,
never production. If freshness or isolation is unprovable, withhold recall.
