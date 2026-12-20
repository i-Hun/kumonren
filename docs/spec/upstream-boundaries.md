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

**G1 (native Engine only):** reproduce the failure scenarios, not the Hermes integration. Kill the invocation before approval, resume in a new process,
assert one gateway dispatch and zero runtime repeats. Force hook failure and ambiguous outcome:
no unbound call or blind retry. Rotate tokens on consecutive turns; reject the old connection.
Offer a second provider and fail the first: no alternate traffic. Observe zero update requests.

## 2. LiteLLM → chapters 10 and 12

`c5c31c52`, 1.116.0: the [licence split](https://github.com/BerriAI/litellm/blob/c5c31c528f0072d0fe29edadb8787780a028516a/LICENSE#L3) and [proxy dependency](https://github.com/BerriAI/litellm/blob/c5c31c528f0072d0fe29edadb8787780a028516a/pyproject.toml#L101)
require a core-only build, not merely deleting one directory. Use [custom auth](https://github.com/BerriAI/litellm/blob/c5c31c528f0072d0fe29edadb8787780a028516a/litellm/proxy/proxy_server.py#L7394)
and [pre-call, response-header and post-call hooks](https://github.com/BerriAI/litellm/blob/c5c31c528f0072d0fe29edadb8787780a028516a/litellm/integrations/custom_logger.py#L473),
not [premium JWT paths](https://github.com/BerriAI/litellm/blob/c5c31c528f0072d0fe29edadb8787780a028516a/litellm/proxy/mcp_server/auth/user_api_key_auth_mcp.py#L316).
Enforce [offline mode](https://github.com/BerriAI/litellm/blob/c5c31c528f0072d0fe29edadb8787780a028516a/litellm/litellm_core_utils/offline_mode.py#L5) plus an egress allow-list.
The [boot guard](https://github.com/BerriAI/litellm/blob/c5c31c528f0072d0fe29edadb8787780a028516a/litellm/proxy/auth/master_key_boot_check.py#L121) has an unsafe override; prohibit it.
Response headers cannot announce a wait before a stream starts. Kumoren owns the bounded queue.

**G1:** inspect SBOM and image for both enterprise package and source; boot offline, deny missing
master key and wrong `mdl`. Inject pre-stream 429 then success: one busy event, one reservation,
one settlement; exhaust the wait and verify rejection. Never restart after the first chunk.

## 3. agentgateway → chapters 4 and 9

`e561e52`: [standalone configuration](https://github.com/agentgateway/agentgateway/blob/e561e52068c83384fc34d84a3bb91e897d550599/crates/agentgateway/src/lib.rs#L841), [JWT/JWKS](https://github.com/agentgateway/agentgateway/blob/e561e52068c83384fc34d84a3bb91e897d550599/crates/agentgateway/src/http/jwt.rs#L173),
[external authorization](https://github.com/agentgateway/agentgateway/blob/e561e52068c83384fc34d84a3bb91e897d550599/crates/agentgateway/src/types/agent_xds.rs#L3642) and [ExtMcp](https://github.com/agentgateway/agentgateway/blob/e561e52068c83384fc34d84a3bb91e897d550599/crates/protos/proto/ext_mcp.proto#L12)
([also v1.8.1](https://github.com/agentgateway/agentgateway/blob/b22a72a024a29699b559ea8df2deb32c7bcb4ccf/crates/protos/proto/ext_mcp.proto#L12)) support enforcement without a fork.
Use CEL for method/tool filters and ExtMcp for raw parameters and response checks. Do not assume
HTTP extAuthz alone gets decoded arguments. Neither JWKS nor a valid signature proves a live `jti`.
The hub supplies revocation checks, catalog, filtered discovery, truncation and protected artifacts.

**G1:** revoke an unexpired token and disconnect the callout; both must deny without upstream traffic.
Change arguments after authorization: deny. Verify hidden tools stay undiscoverable and oversized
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
