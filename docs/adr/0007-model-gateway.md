# ADR-0007: Model gateway

Status: proposed (December 2026)
Amended 20 December 2026: there is no Kumoren enterprise edition ([ADR-0021](0021-fully-open-source.md)); LiteLLM's enterprise directory stays unused for licence reasons; per-turn fuses and 429 shaping added ([ADR-0019](0019-review-items-and-v1-guards.md)).

## Decision
One OpenAI-compatible endpoint. v1: LiteLLM proxy, MIT core only, without its
own spend database; a Kumoren auth hook verifies turn tokens and checks quotas,
usage goes to the hub by callback (if the custom-auth hook is not in the MIT
core, the hook becomes a tiny proxy in front of LiteLLM). Actual serving model recorded on every
response; fallback is an explicit, visible, charged policy; availability probed;
no default model; explicit selection and next-turn switches (ADR-0030);
BYOK; local-only routing for sensitive teams and skills.

## Rejected
- LiteLLM enterprise features: outside the open-source distribution.
- SaaS-first gateways: no air-gapped install.
- Own full gateway: provider streaming and tool-call formats are a maintenance
  trap. An Envoy-based AI gateway stays a replaceable alternative behind the
  same interface.
