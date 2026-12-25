# ADR-0096: A second key of a model, and how hard it thinks

Status: proposed 2026-12-25, together with its code. Needed by [#285](https://github.com/i-Hun/kumonren/issues/285). Amends [ADR-0042](0042-models-through-agentgateway-and-litellm.md).

## Context
A provider refuses a key that is wrong, revoked or without credit, and work stops although the company has a second key. ADR-0042 keeps the routing and retries of LiteLLM off, so that the model is the one the hub reserved for and nothing is bought twice. A model that reasons takes a setting for how much.

## Decision
- A model may have several entries in the list of LiteLLM, one for each key. LiteLLM asks another key of the **same** model when the provider refused the request and made no answer: a wrong key, no credit, a limit, a refused request. After a timeout, a lost connection or a server error it asks nobody again, because the answer may be paid for. There is no fallback to another model ([ADR-0030](0030-model-endpoints-gateway-no-default.md)).
- `KUMONREN_REASONING_EFFORT`, one word of each listed model, is sent as `reasoning_effort`. The provider counts the thinking as output, so it is part of the output limit, of the reservation and of the price.
- The operator writes only who serves each model and with which keys. What LiteLLM may do on its own is one file of ours, the same in Compose and in the chart.
- The gateway in front of LiteLLM takes the key of the hub and passes chat completions alone. Both are optional: the hub still takes any OpenAI-compatible URL.

## Alternatives
- **The keys in the hub, which would try them itself.** The hub would hold the keys of providers, which ADR-0042 keeps out of it.
- **Keys in order of preference (`order` of LiteLLM).** LiteLLM then goes to the next one after every failure, a timeout included.
- **One gateway process for MCP and models.** The hub writes the configuration of the MCP one; a second one with a fixed file couples nothing.

## Consequences
- A key answered with 403 is not followed by another one.
- A refused key is left alone for a few seconds and then tried again, at no cost.
- The budget-based thinking of older Anthropic models is left out of the steps of a turn after a tool call, because the thinking blocks are not kept.
- Not yet: the token of the turn and limits for each person at the gateway, and its spans. It checks one key of the hub and writes a line for each call.
- Not tried with the API of a real provider; the check speaks the format of Anthropic to a stand-in.
