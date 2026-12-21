# Upstream boundaries and release tests

Source review, 20 December 2026. The links pin GitHub archive commits (verify each with
`gzip -dc archive.tar.gz | git get-tar-commit-id`). These are static findings, not results
of running four services. Negative findings mean no suitable contract was identified on the
reviewed path. The G1 tests below are requirements, not reported passes.

## 1. Hermes → chapters 4 and 6

`1a58f091` declares [1.0.6](https://github.com/NousResearch/hermes-agent/blob/1a58f0916756f0d91688f363e3fba24e8f45ae8e/pyproject.toml#L7), not proof of the v1.0.7 release.
Only [v1.0.0 was exercised](hermes-probe.md). The later tree has a [memory entry point](https://github.com/NousResearch/hermes-agent/blob/1a58f0916756f0d91688f363e3fba24e8f45ae8e/plugins/memory/__init__.py#L33),
[prefetch, sync_turn and pre-compression hooks](https://github.com/NousResearch/hermes-agent/blob/1a58f0916756f0d91688f363e3fba24e8f45ae8e/agent/memory_provider.py#L197),
[terminal-backed files](https://github.com/NousResearch/hermes-agent/blob/1a58f0916756f0d91688f363e3fba24e8f45ae8e/tools/builtin/files/tool.py#L409), [interrupt](https://github.com/NousResearch/hermes-agent/blob/1a58f0916756f0d91688f363e3fba24e8f45ae8e/agent/interrupt_control.py#L280)
and [pre-call edits or blocks](https://github.com/NousResearch/hermes-agent/blob/1a58f0916756f0d91688f363e3fba24e8f45ae8e/agent/tool_executor.py#L641). Hook errors can pass through;
[post-call notification](https://github.com/NousResearch/hermes-agent/blob/1a58f0916756f0d91688f363e3fba24e8f45ae8e/agent/tool_executor.py#L298) is too late to prevent dispatch.
[Replay repair](https://github.com/NousResearch/hermes-agent/blob/1a58f0916756f0d91688f363e3fba24e8f45ae8e/agent/replay_cleanup.py#L23) may remove or answer an orphan with unknown effect;
[approval queues](https://github.com/NousResearch/hermes-agent/blob/1a58f0916756f0d91688f363e3fba24e8f45ae8e/approval/gate.py#L125) are process-local ([300 s default](https://github.com/NousResearch/hermes-agent/blob/1a58f0916756f0d91688f363e3fba24e8f45ae8e/approval/context.py#L431)).
[Transport headers](https://github.com/NousResearch/hermes-agent/blob/1a58f0916756f0d91688f363e3fba24e8f45ae8e/tools/mcp/transport.py#L200) are assembled at connection setup;
[auxiliary auto-detection](https://github.com/NousResearch/hermes-agent/blob/1a58f0916756f0d91688f363e3fba24e8f45ae8e/agent/auxiliary_client.py#L4404) can select other credentials.
[Plugin updates](https://github.com/NousResearch/hermes-agent/blob/1a58f0916756f0d91688f363e3fba24e8f45ae8e/hermes_cli/config_defaults.py#L1662) and [version checks](https://github.com/NousResearch/hermes-agent/blob/1a58f0916756f0d91688f363e3fba24e8f45ae8e/hermes_cli/config_defaults.py#L2285) default on.

Re-checked on 21 December 2026 at upstream `main` `4f81c377`: replay cleanup still strips a
dangling `assistant(tool_calls)` tail or answers it with an effect-UNKNOWN notice
(`agent/replay_cleanup.py` `strip_dangling_tool_call_tail`), so Hermes resumes no paused tool
call from an injected result; approval waits remain process-local queues (`tools/approval.py`
`_gateway_queues`, default timeout 300 s). Chapters 4, 6 and 10 no longer rely on such a resume:
the native Engine ends the invocation at a committed checkpoint and continues in a new
invocation ([§6.7.1](06-hermes-lifecycle.md#671-checkpoints)). No chapter assumes a resumed Hermes call.

**G1 (native Engine only):** reproduce the failure scenarios, not the Hermes integration. Kill the invocation before approval, resume in a new process,
assert one gateway dispatch and zero runtime repeats. Force hook failure and ambiguous outcome:
no unbound call or blind retry. Rotate tokens on consecutive turns; reject the old connection.
Offer a second provider and fail the first: no alternate traffic. Observe zero update requests.

## 2. LiteLLM → chapters 10 and 12

`c5c31c52`, 1.116.0: the [licence split](https://github.com/BerriAI/litellm/blob/c5c31c528f0072d0fe29edadb8787780a028516a/LICENSE#L3) and [proxy dependency](https://github.com/BerriAI/litellm/blob/c5c31c528f0072d0fe29edadb8787780a028516a/pyproject.toml#L101)
require a core-only build. Use a separate Gleam policy proxy, not transport hooks or premium JWT paths.
Enforce [offline mode](https://github.com/BerriAI/litellm/blob/c5c31c528f0072d0fe29edadb8787780a028516a/litellm/litellm_core_utils/offline_mode.py#L5) plus an egress allow-list.
The [boot guard](https://github.com/BerriAI/litellm/blob/c5c31c528f0072d0fe29edadb8787780a028516a/litellm/proxy/auth/master_key_boot_check.py#L121) has an unsafe override; prohibit it.
Response headers cannot announce a wait before a stream starts. Kumoren owns the bounded queue.

**G1:** inspect SBOM and image for both enterprise package and source; boot offline, deny missing
master key and wrong `mdl`. Inject proven non-billable pre-stream 429 then success: one busy event, one reservation,
one settlement; exhaust the wait and verify rejection. Never restart after the first chunk.

## 3. agentgateway → chapters 4 and 9

`e561e52`: [standalone configuration](https://github.com/agentgateway/agentgateway/blob/e561e52068c83384fc34d84a3bb91e897d550599/crates/agentgateway/src/lib.rs#L841), [JWT/JWKS](https://github.com/agentgateway/agentgateway/blob/e561e52068c83384fc34d84a3bb91e897d550599/crates/agentgateway/src/http/jwt.rs#L173),
[external authorization](https://github.com/agentgateway/agentgateway/blob/e561e52068c83384fc34d84a3bb91e897d550599/crates/agentgateway/src/types/agent_xds.rs#L3642) and [ExtMcp](https://github.com/agentgateway/agentgateway/blob/e561e52068c83384fc34d84a3bb91e897d550599/crates/protos/proto/ext_mcp.proto#L12)
([also v1.8.1](https://github.com/agentgateway/agentgateway/blob/b22a72a024a29699b559ea8df2deb32c7bcb4ccf/crates/protos/proto/ext_mcp.proto#L12)) support enforcement without a fork.
Use CEL for method/tool filters and ExtMcp for raw parameters and response checks. Do not assume
HTTP extAuthz alone gets decoded arguments. Neither JWKS nor a valid signature proves a live `jti`.
The hub supplies revocation checks, catalog, filtered discovery, truncation and protected artifacts.

**G1:** revoke an unexpired token and disconnect the callout; both must deny without upstream traffic.
Change arguments after authorization: deny. *** hidden tools stay undiscoverable and oversized
results yield a bounded preview plus an artifact that cannot be read after revocation.

## 4. Hindsight → chapters 8 and 10

`8fab6ba`, [1.3.3](https://github.com/vectorize-io/hindsight/blob/8fab6bae82c5f10056434c5b014df2dbd7fc7b5c/hindsight-api-slim/pyproject.toml#L7): use PostgreSQL with [pgvector](https://github.com/vectorize-io/hindsight/blob/8fab6bae82c5f10056434c5b014df2dbd7fc7b5c/hindsight-api-slim/hindsight_api/migrations.py#L95),
[local embeddings and reranking](https://github.com/vectorize-io/hindsight/blob/8fab6bae82c5f10056434c5b014df2dbd7fc7b5c/hindsight-api-slim/hindsight_api/config.py#L605), [strict tags](https://github.com/vectorize-io/hindsight/blob/8fab6bae82c5f10056434c5b014df2dbd7fc7b5c/hindsight-api-slim/hindsight_api/api/http.py#L708)
and [document deletion](https://github.com/vectorize-io/hindsight/blob/8fab6bae82c5f10056434c5b014df2dbd7fc7b5c/hindsight-api-slim/hindsight_api/engine/memory_engine.py#L12165).
[Default tenancy lacks auth](https://github.com/vectorize-io/hindsight/blob/8fab6bae82c5f10056434c5b014df2dbd7fc7b5c/hindsight-api-slim/hindsight_api/extensions/builtin/tenant.py#L10);
load [extensions](https://github.com/vectorize-io/hindsight/blob/8fab6bae82c5f10056434c5b014df2dbd7fc7b5c/hindsight-api-slim/hindsight_api/extensions/__init__.py#L8) and use a hub-only provider,
not [client-selected banks](https://github.com/vectorize-io/hindsight/blob/8fab6bae82c5f10056434c5b014df2dbd7fc7b5c/hindsight-integrations/hermes/settings.py#L299).
The [validator declaration](https://github.com/vectorize-io/hindsight/blob/8fab6bae82c5f10056434c5b014df2dbd7fc7b5c/hindsight-api-slim/hindsight_api/extensions/operation_validator.py#L1166)
has no production invocation found for the [background worker](https://github.com/vectorize-io/hindsight/blob/8fab6bae82c5f10056434c5b014df2dbd7fc7b5c/hindsight-api-slim/hindsight_api/engine/memory_engine.py#L5088).
Disable autonomous consolidation; meter extraction, reflection and [consolidation inference](https://github.com/vectorize-io/hindsight/blob/8fab6bae82c5f10056434c5b014df2dbd7fc7b5c/hindsight-api-slim/hindsight_api/engine/consolidation/consolidator.py#L97).

**G1:** refuse anonymous and forged-bank requests, missing extensions, untagged records and mixed-ACL
inputs. Delete a source and check dependent observations disappear from recall. With no reservation,
assert zero model requests, including from queued workers; with budget, reconcile actual charges.

## 5. Local turn probes — evidence, not release tests

Read the recorded results with `git show e679ed1c:prototypes/agent-turn-spike/README.md`
(substitute each directory below). The common snapshot is
`e679ed1c44de2185ede410a43483bddd939b18ff` in the local spike history,
not a dependency, a checkout requirement for a release or a fresh run.

| Directory under `spikes/` (source revision) | What the probe distinguished | What remains unproved |
|---|---|---|
| `agent_turn` (`cbe73714`) | One typed Hub → Engine turn over dictionary and list fixtures. Foreign project denied before either callback; missing fact differs from denial. | Deterministic formatter and trusted membership, not an LLM, Hindsight, live ACL, authentication, persistence, transport or process boundary. Keep both doubles for contract tests. |
| `otp_loop` (`c0347400`) | Local Qwen2.5-1.5B via llama.cpp, exact `READ atlas`, one synthetic read and `FINAL`; guest denied. Monitored unlinked Engine dies before read, same Hub accepts a new worker. | Prompted text with a user-role observation, not native tool calling or MCP. Serial dispatch, no Hub recovery. Killing a worker does not establish inference cancellation or zero charges. |
| `durable_turns` (`e679ed1c`) | Controlled model; same-agent queue, independent workers and two Hubs contending for a pre-seeded row. At READ COMMITTED lock before a separate lookup. Changed payload conflicts; rollback and lost reply after commit tested. After verified Hub and linked worker deaths, manual restart and client retry read PostgreSQL lazily. Seven keys, one effect each in the same transaction, no uniqueness constraint on effects. | Linked workers share Hub failure. No external exactly-once, automatic queue recovery, leadership failover, shared team identity, RLS, sandbox or inference benchmark. |

For production, commit intent briefly; never hold the probe lock through inference.
Recheck context revision, authority and epoch on commit. Exercise lost replies and
ambiguous external writes against the recipient's own deduplication or reconciliation
contract ([§4](04-planes-and-contracts.md), [AT-B06 and AT-B14](16-acceptance-and-release.md)).
None of these runs satisfies those tests or the [pre-G1 measurement](03-components.md#37-backend-measurements-adr-0018).
