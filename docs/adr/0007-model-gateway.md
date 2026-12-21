# ADR-0007: Model gateway

Status: proposed (December 2026); amended 20 December 2026.

## Context
Every model call must be authorized, metered and attributable, on-prem and air-gapped.

## Decision
- One OpenAI-compatible endpoint: the Gleam policy proxy checks tokens and reserves/settles via the hub. Behind it, isolated LiteLLM MIT core without a spend database; enterprise features unused.
- Actual serving model recorded on every response; fallback explicit, visible and charged; availability probed; no default model; switches at the next turn ([ADR-0030](0030-model-endpoints-gateway-no-default.md)); BYOK; local-only routing for sensitive teams.
- Root reservation, sublimits and settlement: [§10.7](../spec/10-models-and-compute.md). Unknown outcome keeps maximum exposure; replayed settlement never double charges or double frees.
- Rejected: SaaS-first gateways; own full gateway (an Envoy-based AI gateway stays a replaceable option).

## Consequences
- Provider protocols stay behind one interface.
