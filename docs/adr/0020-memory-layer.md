# ADR-0020: Memory as a separate layer: three levels, two carriers, governed promotion

Status: accepted by the owner ([#70](https://github.com/i-Hun/kumonren/issues/70)): engines 2026-12-24, recall latency bound 2026-12-25; proposed 2026-12-20. Refines the memory part of [ADR-0004](0004-state-in-postgres.md). Requirements: [§8](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/08-memory-and-knowledge.md).

## Context
Agents need continuity without a live pod, team memory, and governed organisation knowledge.

## Decision
- **One path:** the hub checks rights and reads records from its PostgreSQL database. A search engine behind the memory port supplies candidates, never authority. Both adapters must pass the same contract tests.
- With search configured, use Hindsight by default or the hub's PostgreSQL with multilingual-e5-small vectors. Both use `BAAI/bge-reranker-v2-m3`. Change `KUMONREN_MEMORY_ENGINE`, restart the hub and run `rebuild-memory-index` ([Compose](../../deploy/compose/memory.yaml)). No automatic failover or parallel indexing.
- Operations: scoped retain, recall, correction, deletion, export. Sessions, tasks, checkpoints are never recall-authoritative.
- Levels: personal, team, organisation. Carriers: `KUMONREN_HOME` ([ADR-0024](0024-private-team-agent-state-single-steward.md)), memory service.
- Pods never call the service; the hub checks principal, operation, scope, provenance and source ACLs per call; unknown lineage denies.
- Promotion (`memory.propose`, "share with team") is explicit and reviewed, never automatic; team and organisation items are superseded only explicitly (`valid_until`, `superseded_by`); tainted input needs consent for personal retain and a visible mark on proposals.
- Acceptance gate: recall@5 ≥ 0.84 on 50 synthetic questions (precision@5 cannot exceed 0.28 here) and recall p95 ≤ 5 s through the hub at concurrency four.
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

The threshold is 0.84: Hindsight fails it with its default reranker and passes it with bge-reranker-v2-m3. Both finished adapters scored 0.93 through the hub.

Latency through the hub, 10,000 records, 500 queries, embeddings and reranking on an NVIDIA GeForce RTX 3080 Laptop GPU: Hindsight at concurrency four took 1,083 ms p50 and **1,438 ms p95** with no errors (one-minute load 8.4 to 9.7 on 16 threads), within the 5 s bound. A single client saw 528/833 ms, but load rose from 9.3 to 29. PostgreSQL at concurrency four took 3,313/8,909 ms with eight errors while load rose from 33 to 59, so this is not a usable comparison and its latency is not established. CPU-only latency was not measured through the hub: under a load of 27 to 95, reranking 200 records on CPU took 24 to 106 s, so plan a GPU for the reranker.

The Hindsight reranker variants were run against a server started by hand, then `hindsight.py quality --url http://127.0.0.1:18888`; `--reranker <model>` now does this for a local cross-encoder in its own container. The reference is `run.py rerank`, here with the reranker on a GPU (`--device cuda`):

```sh
docker run --rm -d -p 127.0.0.1:18888:8888 -e HINDSIGHT_API_LLM_PROVIDER=none \
  -e HINDSIGHT_API_RERANKER_PROVIDER=rrf ghcr.io/vectorize-io/hindsight-api
# other cross-encoder: HINDSIGHT_API_RERANKER_PROVIDER=local, HINDSIGHT_API_RERANKER_LOCAL_MODEL=<model>
```

## Consequences
- Back up the records, not either derived index. After restore, rebuild before search. When switching away from Hindsight keep it reachable until the command confirms removal of the old index. See [backup](../BACKUP.md).
- Re-embedding: new bank behind an alias. Recall latency budgets: [§8](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/08-memory-and-knowledge.md).
