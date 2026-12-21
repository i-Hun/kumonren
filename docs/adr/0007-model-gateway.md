# ADR-0007: Model gateway

Status: proposed 2026-12; amended 2026-12-20.

## Context
Every model call must be authorized, metered and attributable, on-prem and air-gapped.

## Decision
- One OpenAI-compatible endpoint: Gleam policy proxy checks tokens, reserves/settles via the hub; behind it isolated LiteLLM MIT core, no spend database, enterprise features unused.
- Actual serving model recorded per response; fallback explicit, visible, charged; availability probed; no default model; switch at next turn ([ADR-0030](0030-model-endpoints-gateway-no-default.md)); BYOK; local-only routing for sensitive teams.
- Root reservation, sublimits, settlement: [§10.7](../spec/10-models-and-compute.md). Unknown outcome keeps maximum exposure; replayed settlement never double charges or frees.
- No SaaS-first or own full gateway (Envoy-based AI gateway stays a replaceable option).

## Consequences
- Provider protocols stay behind one interface.
