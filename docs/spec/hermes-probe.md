# Can unchanged Hermes suspend a tool call and resume it elsewhere?

**Archived comparison only.** [ADR-0014](../adr/0014-agent-runtime-hermes-python.md) mandates the native Gleam Engine; no Hermes integration ships or gates release.

**Verdict: partial.** Tested [hermes-agent v1.0.0](https://github.com/NousResearch/hermes-agent/tree/2e0157dd930767521e3f9ed1a7f61a7b59a0576d) (commit `2e0157dd`). It can persist an unanswered call, expose its arguments before execution and consume an external result **as history for a new turn**. That is not a durable paused invocation, an execution fence or a model policy. All 17 fixture modes passed.

| Question | Result |
|---|---|
| Pause inside a tool? | Only a live wait, veto or cancellation; no durable, releasable pending call. |
| Transfer to another process? | Yes for the transcript; not for thread, cursor or pending-operation record. |
| Inject a result without replay? | Yes as a new turn, not stack resumption; a re-proposed identical call got a new ID (`call_17_d2`) and ran again. |
| Intercept before mutation? | Yes for plugin dispatch (`pre_tool_call` saw arguments; block and raising callback both stopped it); not proof that every effect passes the hook. |
| Enforce one model? | On the tested route only: configured fallback sent a second request, auxiliary calls used their own model, a mismatched response model was accepted. |

Consequences, kept by the native Engine: bind a durable operation key to call, tool, authority and arguments digest at the sole effect gateway; yield at a durable checkpoint, not process death; resolve once with fenced writers and gate re-proposals against the ledger; enforce routing outside the agent.

Not established: one synchronous Chat Completions route with a fake endpoint; no real jobs, MCP, providers, parallel dispatch, crash recovery or live migration.
