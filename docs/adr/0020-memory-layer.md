# ADR-0020: Memory as a separate layer: three levels, two carriers, governed promotion

Status: accepted 2026-12-24 by the owner, who chose both engines and that they can be exchanged; proposed 2026-12-20. Refines the memory part of [ADR-0004](0004-state-in-postgres.md). Requirements: [§8](https://github.com/i-Hun/kumoren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/08-memory-and-knowledge.md).

## Context
Agents need continuity without a live pod, team memory, governed organisation knowledge.

## Decision
- **One path:** only the hub reaches memory. Its records in PostgreSQL are the source of truth ([`packages/memory`](../../packages/memory/src/memory.gleam)).
- **Replaceable search engine:** search stands behind one port and the deployment setting `KUMOREN_MEMORY_ENGINE`; changing it needs no code change. Default: Hindsight (MIT) with the reranker bge-reranker-v2-m3. Second: PostgreSQL of the hub, multilingual-e5-small vectors (exact cosine over `bytea`, no pgvector) with the same reranker for the best 300. Every engine passes the shared contract tests.
- **An index is derived.** One command builds it again from the records and empties the engine that was left, or warns that it could not: never a second index. The operator switches by hand; no automatic failover.
- **The hub decides rights, not the engine.** An engine gets the allowed scopes and returns only ids; the hub then reads rights and texts as they are now. So a right that was taken away works at once on a warm index, and a wrong engine discloses nothing.
- Operations: the personal agent recalls its person's and their teams' records and remembers only personal ones; a team's agent recalls that team; a person corrects, deletes, exports. Sessions, tasks, checkpoints are never recall-authoritative.
- Consent: once a conversation holds a tool result, other than of `remember` or a `recall` of own records, the person allows each `remember`. It guards against outside text, not a compromised engine reporting its own journal.
- Levels: personal, team, organisation. Carriers: `KUMOREN_HOME` ([ADR-0024](0024-private-team-agent-state-single-steward.md)), memory service.
- Pods never call the service; the hub checks principal, operation, scope, provenance and source ACLs per call; unknown lineage denies.
- Promotion to a team stays a step of the person (`memory.propose`, "share with team"): explicit and reviewed, never automatic; team and organisation items are superseded only explicitly (`valid_until`, `superseded_by`); tainted input needs a visible mark on proposals.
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
| Through the hub, `hindsight` as in `memory.yaml` | 0.930 | 0.950 | 0.900 |
| Through the hub, `postgres` | 0.930 | 0.950 | 0.900 |

The first two Hindsight rows are one result. Its default reranker, `hindsight-ai/hs-rerank-1` (no Russian on its model card), rescores all 200 records: embeddings were not tested. With `cross-encoder/mmarco-mMiniLMv2-L12-H384-v1` as the reranker it scored 0.64 (en 0.60, ru 0.70), without a cross-encoder 0.29.

Hindsight and the reference returned the same five records in the same order for all 50 questions, rescoring all 200: the gain is the reranker's. The set cannot compare retrieval before reranking.

The threshold is 0.84: Hindsight fails it with its default reranker, passes with bge-reranker-v2-m3. p95 (bound 300 ms) is **not measured** yet: no quiet host window. On its CPU bge-reranker-v2-m3 took 24 to 106 s for 200 records, so it needs a GPU: on a CPU searches hit the 10 s limit of the hub.

Hindsight reranker variants ran on a hand-started server, then `hindsight.py quality --url http://127.0.0.1:18888`; `--reranker <model>` does this for a local cross-encoder in its own container. Reference, on a GPU: `run.py rerank --device cuda`.

```sh
docker run --rm -d -p 127.0.0.1:18888:8888 -e HINDSIGHT_API_LLM_PROVIDER=none \
  -e HINDSIGHT_API_RERANKER_PROVIDER=rrf ghcr.io/vectorize-io/hindsight-api
# other cross-encoder: HINDSIGHT_API_RERANKER_PROVIDER=local, HINDSIGHT_API_RERANKER_LOCAL_MODEL=<model>
```

## Consequences
- No engine is in the backup: a restore builds the index again. The dump leaves out the data of `memory.vector`. After a change of the embedding model run `rebuild-memory-index`: nothing detects it.
- Hindsight needs no plugin of ours: it holds one bank and takes one key. Recall latency budgets: [§8](https://github.com/i-Hun/kumoren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/08-memory-and-knowledge.md).
