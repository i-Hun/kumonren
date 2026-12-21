# Can unchanged Hermes suspend a tool call and resume it elsewhere?

**Archived comparison.** [ADR-0014](../adr/0014-agent-runtime-hermes-python.md) mandates the native Gleam Engine; no Hermes integration ships or gates release.

**Verdict: partial** for [hermes-agent v1.0.0](https://github.com/NousResearch/hermes-agent/tree/2e0157dd930767521e3f9ed1a7f61a7b59a0576d) (`2e0157dd`), 17 fixture modes passed: persists an unanswered call, exposes arguments pre-execution, takes an external result **as history for a new turn**; no durable paused invocation, execution fence, model policy.

- Pause inside a tool: live wait, veto, cancel only; no durable releasable pending call.
- Transfer to another process: transcript only; no thread, cursor, pending-operation record.
- Inject a result without replay: only as a new turn; a re-proposed identical call got new ID `call_17_d2` and ran again.
- Intercept before mutation: plugin dispatch yes (`pre_tool_call` saw arguments; block or raising callback stopped it); no proof every effect passes the hook.
- Enforce one model: no; fallback sent a second request, auxiliary calls used own model, mismatched response model accepted.

Native Engine rules: [§6.7](06-hermes-lifecycle.md#67-resume-api). Scope: one synchronous Chat Completions route, fake endpoint; untested: real jobs, MCP, providers, parallel dispatch, crash recovery, live migration.
