# ADR-0030: Model endpoints, mandatory gateway, no default model

Status: accepted 2026-12-20. Closes review B10. Refines [ADR-0007](0007-model-gateway.md). Amended by [ADR-0042](0042-models-through-agentgateway-and-litellm.md).

## Context
A direct route made limits soft; a silent default model hid capability mismatches.

## Decision
- Hub registry of OpenAI-compatible endpoints; capability probes; health never reroutes.
- **No default model**: `409 model_not_selected` until the user picks one.
- Switches need confirmation (`412`); fallback opt-in and shown.
- The hub reservation precedes agentgateway and LiteLLM transport; `503`, never bypass.
- Reserve an upper bound per `request_id` (§10.7); route mismatch fails the turn.
- Rules: [§10](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/10-models-and-compute.md).

## Consequences
- Each model request costs a hub reservation round trip (p95 < 20 ms); a hub outage stops model traffic.
