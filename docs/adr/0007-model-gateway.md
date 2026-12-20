# ADR-0007: Model gateway

Status: proposed (December 2026)
Amended 20 December 2026: there is no Kumoren enterprise edition ([ADR-0021](0021-fully-open-source.md)); LiteLLM's enterprise directory stays unused for licence reasons; per-turn fuses and 429 shaping added ([ADR-0019](0019-review-items-and-v1-guards.md)).

## Decision
One OpenAI-compatible endpoint: the Gleam policy proxy checks tokens and reserves and settles
via the Hub. Behind it, isolated LiteLLM MIT core has no spend database. Actual serving model recorded on every
response; fallback is an explicit, visible, charged policy; availability probed;
no default model; explicit selection and next-turn switches (ADR-0030);
BYOK; local-only routing for sensitive teams and skills.

## Rejected
- LiteLLM enterprise features: outside the open-source distribution.
- SaaS-first gateways: no air-gapped install.
- Own full gateway: provider streaming and tool-call formats are a maintenance
  trap. An Envoy-based AI gateway stays a replaceable alternative behind the
  same interface.
