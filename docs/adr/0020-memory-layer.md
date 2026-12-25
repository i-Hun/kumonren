# ADR-0020: Memory as a separate layer: three levels, two carriers, governed promotion

Status: proposed 2026-12-20. Refines the memory part of [ADR-0004](0004-state-in-postgres.md). Requirements: [§8](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/08-memory-and-knowledge.md).

## Context
Agents need continuity without a live pod, team memory, and governed organisation knowledge.

## Decision
- **One path:** the hub's typed Gleam `MemoryPort` ([§8.1.1](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/08-memory-and-knowledge.md#811-typed-gleam-port-kum-memory-port)). First adapter: Hindsight (MIT) via Kumonren `TenantExtension` (hub-signed requests only) and `OperationValidatorExtension` (refuses any bank, tag or operation outside the claims). No second or in-house engine behind the port; another adapter must pass the shared contract tests.
- Operations: scoped retain, recall, correction, deletion, export. Sessions, tasks, checkpoints are never recall-authoritative.
- Levels: personal, team, organisation. Carriers: `KUMONREN_HOME` ([ADR-0024](0024-private-team-agent-state-single-steward.md)), memory service.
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
| Hindsight, default embeddings, reranker bge-reranker-v2-m3 | 0.930 | 0.950 | 0.900 |
| Reference: dense baseline + bge-reranker-v2-m3, no Hindsight | 0.930 | 0.950 | 0.900 |

The first two Hindsight rows are one result seen twice. Its default reranker, `hindsight-ai/hs-rerank-1` (its model card does not list Russian), rescores all 200 records for every question, so the embeddings cannot change the order: the score belongs to the reranker, and embeddings were not tested by it. With `cross-encoder/mmarco-mMiniLMv2-L12-H384-v1` as the reranker it scored 0.64 (en 0.60, ru 0.70), without a cross-encoder 0.29.

`BAAI/bge-reranker-v2-m3` was the one further reranker tried; questions, records and threshold did not change. Hindsight and the reference returned the same five records in the same order for all 50 questions. Both rescore all 200 records, so on this set the gain belongs to the reranker, not to Hindsight. The set is too small to compare retrieval before reranking.

The proposed threshold is 0.84: Hindsight fails it with its default reranker and passes it with bge-reranker-v2-m3. The 300 ms p95 bound is **not measured**, so the gate as a whole is not passed and the decision returns to the owner. The host (16 threads) had no quiet window: load average 27 to 95 over all runs. Earlier runs gave a p95 of 6 to 9 s on 200 records, and the run on 10,000 records was stopped after ingestion. Under that load bge-reranker-v2-m3 on CPU took 24 to 106 s to rescore 200 records; this is not a p95, but it makes 300 ms on CPU unlikely.

The Hindsight reranker variants were run against a server started by hand, then `hindsight.py quality --url http://127.0.0.1:18888`; `--reranker <model>` now does this for a local cross-encoder in its own container. The reference is `run.py rerank`, here with the reranker on a GPU (`--device cuda`):

```sh
docker run --rm -d -p 127.0.0.1:18888:8888 -e HINDSIGHT_API_LLM_PROVIDER=none \
  -e HINDSIGHT_API_RERANKER_PROVIDER=rrf ghcr.io/vectorize-io/hindsight-api
# other cross-encoder: HINDSIGHT_API_RERANKER_PROVIDER=local, HINDSIGHT_API_RERANKER_LOCAL_MODEL=<model>
```

## Consequences
- Hindsight is in the platform backup with its own role; restores stay fenced until [§13](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/13-operations-and-recovery.md) replay passes.
- Re-embedding: new bank behind an alias. Recall latency budgets: [§8](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/08-memory-and-knowledge.md).
