# ADR-0007: Model gateway

Status: accepted 2026-12-23, proposed 2026-12; amended 2026-12-20. Amended by [ADR-0042](0042-models-through-agentgateway-and-litellm.md). Not built yet: both gateways, fallback, own keys of a user, local-only routing.

## Context
Every model call must be authorized, metered and attributable, on-prem and air-gapped.

## Decision
- One OpenAI-compatible endpoint: the hub reserves and settles around the call; agentgateway checks tokens and limits; behind it LiteLLM MIT core holds provider keys, no spend database, enterprise features unused ([ADR-0042](0042-models-through-agentgateway-and-litellm.md)).
- Actual serving model recorded per response; fallback explicit, visible, charged; availability probed; no default model; switch at next turn ([ADR-0030](0030-model-endpoints-gateway-no-default.md)); BYOK; local-only routing for sensitive teams.
- Root reservation, sublimits, settlement: [§10.7](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/10-models-and-compute.md). Unknown outcome keeps maximum exposure; replayed settlement never double charges or frees.
- No SaaS-first or own full gateway (Envoy-based AI gateway stays a replaceable option).

## Consequences
- Provider protocols stay behind one interface.
