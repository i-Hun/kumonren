# ADR-0042: No LiteLLM

Status: proposed. Would amend [ADR-0007](0007-model-gateway.md) and [ADR-0030](0030-model-endpoints-gateway-no-default.md).

## Context
Only OpenAI-compatible endpoints are allowed, and retries, routing and fallback are switched off. LiteLLM would only forward requests, while seeing the provider keys. In 2026 it was compromised twice: a PyPI package in March, and version 1.107.0 with its Docker images in October.

## Decision
- Our Gleam proxy calls the provider directly, adds the key, reserves and records the cost.
- If a ready layer is needed later, look first at agentgateway, which is already planned for MCP.

## Alternatives
- **Keep LiteLLM pinned and isolated.** Useful once many provider formats are needed. Today it is one more Python service with access to keys.

## Consequences
- A provider with another format needs an adapter of our own.
