# ADR-0042: Models through agentgateway and LiteLLM

Status: accepted 2026-12-22 (owner decision). Amends [ADR-0007](0007-model-gateway.md) and [ADR-0030](0030-model-endpoints-gateway-no-default.md). Replaces the earlier proposal "No LiteLLM". Amended by [ADR-0096](0096-second-key-and-reasoning-effort.md) (proposed).

## Context
The hub must reserve money before a model call and record the real cost after it. The engine must never see a provider key. The earlier proposal put both jobs into our own Gleam proxy that calls providers directly. The money part does not need a proxy: the hub already reserves and settles around the call. What remains for a proxy is transport, keys, provider formats, limits and an access log, and ready projects do that.

## Decision
- Path of a model call: hub `models` reserves and marks the request as sent → agentgateway → LiteLLM → provider → hub settles.
- agentgateway is the single exit for models and MCP ([ADR-0006](0006-mcp-hub.md)): it checks the hub-signed token, applies token limits per person, and writes the access log and OpenTelemetry spans.
- LiteLLM holds provider keys and translates provider formats. Its routing, retries and fallback stay off, so the model in the answer is the model the hub reserved for ([ADR-0030](0030-model-endpoints-gateway-no-default.md)). Its spend database is not used: money lives only in the hub.
- The hub talks to one OpenAI-compatible URL from configuration. No provider key in the hub or the engine.
- Versions of agentgateway and LiteLLM are pinned by image digest.

## Alternatives
- **Own Gleam proxy calling providers directly.** One adapter per provider format, our own key handling and egress rules, and nothing the hub needs that the ready pair lacks.
- **agentgateway straight to providers, without LiteLLM.** agentgateway knows many providers. LiteLLM stays because the company already runs it for our models.

## Consequences
- Two processes on the model path. If either is down, the call fails and the reservation follows the unknown-outcome rule.
- A new provider format is a LiteLLM setting, not our code.
- The provider adapter of `packages/models` is an OpenAI-compatible HTTP client to agentgateway.
