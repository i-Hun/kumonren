# ADR-0030: Model endpoints, mandatory gateway, no default model

Status: accepted (20 December 2026). Closes review B10. Refines [ADR-0007](0007-model-gateway.md).
Post-probe amendment to `5d6d9df`.

## Context
A direct route made limits soft, and a silent default model hid capability mismatches.

## Decision
- Hub registry of OpenAI-compatible endpoints; capability probes; health never reroutes.
- **No default model**: `409 model_not_selected` until the user picks one.
- Switches need confirmation (`412`); fallback is opt-in and shown.
- A Gleam policy proxy precedes LiteLLM transport; `503`, never bypass.
- Reserve an upper bound per `request_id` (§10.7); route mismatch fails the turn.
- Rules: [chapter 10](../spec/10-models-and-compute.md).

## Consequences
- Each model request costs a hub reservation round trip (p95 < 20 ms); a hub outage stops model traffic.
