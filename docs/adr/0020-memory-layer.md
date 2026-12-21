# ADR-0020: Memory as a separate layer: three levels, two carriers, governed promotion

Status: proposed (20 December 2026). Refines the memory part of [ADR-0004](0004-state-in-postgres.md). Requirements: [§8](../spec/08-memory-and-knowledge.md).

## Context
Agents need continuity without a live pod, plus team memory and governed organisation knowledge with owners, sources and access rules.

## Decision
- **One path:** the hub's typed Gleam `MemoryPort` ([§8.1.1](../spec/08-memory-and-knowledge.md#811-typed-gleam-port-kum-memory-port)). The first adapter calls Hindsight (MIT) through Kumoren `TenantExtension` (hub-signed requests only) and `OperationValidatorExtension` (refuses any bank, tag or operation not in the claims). No second memory engine behind the port, no in-house engine; another adapter must pass the shared contract tests.
- Mandatory operations: scoped retain, recall, correction, deletion, export. Sessions, tasks and checkpoints are never recall-authoritative.
- Levels: personal, team, organisation. Carriers: `KUMOREN_HOME` ([ADR-0024](0024-private-team-agent-state-single-steward.md)) and the memory service.
- Pods never call the service; the hub checks principal, operation, scope, provenance and source ACLs on every call; unknown lineage denies.
- Promotion (`memory.propose` or "share with team") is explicit and reviewed, never automatic; team and organisation items are superseded only explicitly (`valid_until`, `superseded_by`); tainted input needs consent for personal retain and a visible mark on proposals.
- Spike gate: 50 synthetic recall questions; Hindsight must beat an external baseline by ≥ 15 % precision@5 within the recall p95 SLO (assumption until the spike).
- Organisation knowledge: Unity Ontology model and MCP contract, not the component. PostgreSQL owns ontology, facts, ACLs and publication; Git owns page bodies; imports are proposals; no graph service in v1.

## Consequences
- Hindsight is in the platform backup with its own role; restores stay fenced until [§13](../spec/13-operations-and-recovery.md) replay passes.
- Re-embedding uses a new bank behind an alias.
- Recall latency budgets: [§8](../spec/08-memory-and-knowledge.md).
