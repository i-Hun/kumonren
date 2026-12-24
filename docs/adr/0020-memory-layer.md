# ADR-0020: Memory as a separate layer: three levels, two carriers, governed promotion

Status: proposed 2026-12-20. Refines the memory part of [ADR-0004](0004-state-in-postgres.md). Requirements: [§8](https://github.com/i-Hun/kumoren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/08-memory-and-knowledge.md).

## Context
Agents need continuity without a live pod, team memory, and governed organisation knowledge.

## Decision
- **One path:** the hub's typed Gleam `MemoryPort` ([§8.1.1](https://github.com/i-Hun/kumoren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/08-memory-and-knowledge.md#811-typed-gleam-port-kum-memory-port)). First adapter: Hindsight (MIT) via Kumoren `TenantExtension` (hub-signed requests only) and `OperationValidatorExtension` (refuses any bank, tag or operation outside the claims). No second or in-house engine behind the port; another adapter must pass the shared contract tests.
- Operations: scoped retain, recall, correction, deletion, export. Sessions, tasks, checkpoints are never recall-authoritative.
- Levels: personal, team, organisation. Carriers: `KUMOREN_HOME` ([ADR-0024](0024-private-team-agent-state-single-steward.md)), memory service.
- Pods never call the service; the hub checks principal, operation, scope, provenance and source ACLs per call; unknown lineage denies.
- Promotion (`memory.propose`, "share with team") is explicit and reviewed, never automatic; team and organisation items are superseded only explicitly (`valid_until`, `superseded_by`); tainted input needs consent for personal retain and a visible mark on proposals.
- Spike gate (assumption until run): on 50 synthetic recall questions Hindsight beats an external baseline by ≥ 15 % precision@5 within the recall p95 SLO.
- Organisation knowledge: Unity Ontology model and MCP contract, not the component. PostgreSQL owns ontology, facts, ACLs, publication; Git owns page bodies; imports are proposals; no graph service in v1.

## Spike measurement, 2026-12-24
`test/scenarios/memory_recall` (50 synthetic questions, 200 records, recall@5; method and threshold in `run.py`):

| Engine | Score | en | ru |
| --- | --- | --- | --- |
| PostgreSQL full text | 0.480 | | |
| Dense baseline, multilingual-e5-small | 0.730 | | |
| Hindsight, default embeddings (bge-small-en-v1.5) | 0.740 | 0.767 | 0.700 |
| Hindsight, multilingual-e5-small | 0.740 | 0.767 | 0.700 |

The proposed threshold is 0.84, so Hindsight does not pass the gate and is not taken; the decision returns to the owner. The same Hindsight without its cross-encoder (`HINDSIGHT_API_RERANKER_PROVIDER=rrf`) scored 0.29. The 300 ms p95 bound was not evaluated: the host was heavily loaded (load average 27 to 64), p95 on 200 records was 6 to 9 s, and the run on 10,000 records was stopped after ingestion.

## Consequences
- Hindsight is in the platform backup with its own role; restores stay fenced until [§13](https://github.com/i-Hun/kumoren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/13-operations-and-recovery.md) replay passes.
- Re-embedding: new bank behind an alias. Recall latency budgets: [§8](https://github.com/i-Hun/kumoren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/08-memory-and-knowledge.md).
