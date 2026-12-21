# Upstream boundaries and release tests

Static source review, 20 December 2026, at pinned archive commits; not runs of the services. G1 tests below are requirements, not passes.

## 1. Hermes → chapters 4 and 6

Comparison only: `1a58f091` declares 1.0.6; only [v1.0.0 was exercised](hermes-probe.md). Re-checked 21 December 2026 at `main` `4f81c377`: replay cleanup strips or answers a dangling call with an effect-unknown notice, and approval waits are process-local (300 s). No chapter assumes a resumed Hermes call; the native Engine continues in a new invocation from a committed checkpoint ([§6.7.1](06-hermes-lifecycle.md#671-checkpoints)).

**G1 (native Engine):** kill before approval, resume in a new process: one gateway dispatch, zero runtime repeats. Hook failure or ambiguous outcome: no unbound call or blind retry. Old turn tokens rejected. No alternate provider traffic; zero update requests.

## 2. LiteLLM → chapters 10 and 12

`c5c31c52`, 1.116.0: core-only build, separate Gleam policy proxy, offline mode plus egress allow-list, unsafe boot override prohibited; Kumoren owns the bounded queue.

**G1:** no enterprise package in SBOM or image; offline boot denies missing master key and wrong `mdl`. Pre-stream 429 then success: one busy event, one reservation, one settlement; exhausted wait rejects. Never restart after the first chunk.

## 3. agentgateway → chapters 4 and 9

`e561e52` (ExtMcp also in v1.8.1): enforcement without a fork. CEL filters methods/tools; ExtMcp checks raw parameters and responses. JWKS does not prove a live `jti`; the hub supplies revocation, catalog, discovery filtering, truncation and artifacts.

**G1:** revoked token or lost callout denies without upstream traffic; changed arguments deny; hidden tools stay hidden; oversized results give a preview plus an artifact unreadable after revocation.

## 4. Hindsight → chapters 8 and 10

`8fab6ba`, 1.3.3: PostgreSQL with pgvector, local embeddings, strict tags, document deletion. Default tenancy lacks auth: load extensions, use a hub-only provider, no client-selected banks. Disable autonomous consolidation; meter all inference.

**G1:** refuse anonymous, forged-bank, untagged and mixed-ACL input; deleting a source removes dependent observations; no reservation means zero model requests.

## 5. Local turn probes — evidence, not release tests

Three spikes at local snapshot `e679ed1c` (`agent_turn`, `otp_loop`, `durable_turns`) showed a typed Hub → Engine turn with denial before callbacks, a local model loop surviving Engine death, and PostgreSQL-backed durable turns with one effect per key. They prove no LLM tool calling, recovery, failover, exactly-once or benchmark. For production, commit intent briefly, never hold a lock through inference, and recheck revision, authority and epoch on commit. None satisfies [AT-B06 and AT-B14](16-acceptance-and-release.md) or the [pre-G1 measurement](03-components.md#37-backend-measurements-adr-0018).
