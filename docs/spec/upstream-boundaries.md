# Upstream boundaries and release tests

Static review at pinned commits (20 December 2026); G1 tests are requirements, not passes.

## 1. Hermes → chapters 4 and 6

Comparison only (`1a58f091` = 1.0.6; [v1.0.0 probe](hermes-probe.md)). `main` `4f81c377`: replay cleanup strips or answers a dangling call with an effect-unknown notice; approval waits process-local (300 s). No chapter resumes a Hermes call; the Engine continues in a new invocation from a committed checkpoint ([§6.7.1](06-hermes-lifecycle.md#671-checkpoints)).

**G1 (native Engine):** kill before approval, resume in a new process → one gateway dispatch, zero runtime repeats; hook failure/ambiguous outcome → no unbound call, no blind retry; old turn tokens rejected; no alternate provider traffic; no update requests.

## 2. LiteLLM → chapters 10 and 12

`c5c31c52`, 1.116.0: core-only build, separate Gleam policy proxy, offline + egress allow-list, no unsafe boot override; Kumoren owns the bounded queue.

**G1:** no enterprise package in SBOM/image; offline boot denies missing master key and wrong `mdl`; pre-stream 429 then success → one busy event, one reservation, one settlement; exhausted wait rejects; never restart after the first chunk.

## 3. agentgateway → chapters 4 and 9

`e561e52` (ExtMcp also in v1.8.1), no fork: CEL filters methods/tools, ExtMcp checks raw parameters and responses. JWKS cannot prove a live `jti`; hub supplies revocation, catalog, discovery filtering, truncation, artifacts.

**G1:** revoked token or lost callout denies with no upstream traffic; changed arguments deny; hidden tools stay hidden; oversized result → preview + artifact, unreadable after revocation.

## 4. Hindsight → chapters 8 and 10

`8fab6ba`, 1.3.3: PostgreSQL + pgvector, local embeddings, strict tags, document deletion. No tenancy auth: load extensions, hub-only provider, no client-selected banks; disable autonomous consolidation; meter all inference.

**G1:** refuse anonymous, forged-bank, untagged, mixed-ACL input; source deletion removes dependent observations; no reservation → zero model requests.

## 5. Local turn probes — evidence, not release tests

Spikes at `e679ed1c` (`agent_turn`, `otp_loop`, `durable_turns`): typed Hub → Engine turn denying before callbacks; model loop surviving Engine death; one effect per key. Unproven: LLM tool calling, recovery, failover, exactly-once, benchmarks. Production: brief intent commit, no lock through inference, recheck revision/authority/epoch on commit. None satisfies [AT-B06 and AT-B14](16-acceptance-and-release.md) or the [pre-G1 measurement](03-components.md#37-backend-measurements-adr-0018).
