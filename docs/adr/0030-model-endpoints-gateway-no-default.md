# ADR-0030: Model endpoints, mandatory gateway, no default model

Status: accepted (20 December 2026).

Closes review **B10**. In the company profile the model gateway is mandatory, or an equivalent
gateway that makes the same checks, with no bypass on failure. Budget is reserved before every
model request and settled after it by a unique request id, including provider `429`, a broken
stream and nested delegated calls. API capabilities (tool calling, streaming) are probed, and the
actual route is stored in the audit. It records owner decision 7: **there is no default model**.
The operator registers any OpenAI-compatible endpoint, and the user explicitly picks an allowed
model and may switch on request. This also resolves the open question "default model endpoint for
the pilot" of [../spec/03-components.md](../spec/03-components.md): the pilot has no default model
either. Refines [ADR-0007](0007-model-gateway.md).

## Context

ADR-0007 chose LiteLLM's proxy as the model gateway. The architecture still allowed a direct route
from agents to an endpoint when the gateway was switched off. The review found three gaps:

1. **Hard limits were not hard.** With a direct route, no component counts tokens or refuses a
   request, so a team limit marked "hard stop" stops nothing. Even with the gateway, counting
   after the fact lets concurrent turns overshoot a limit.
2. **Unclear accounting at the edges.** The design did not say what is charged on a provider `429`,
   on a stream that breaks after output began, when a gateway replica dies mid-request, or who
   pays in a delegated chain A→B→C.
3. **A silent default.** A configured default model, and fallback to "any healthy model", make the
   model that answered a user something the user did not choose. They also hide capability
   mismatches: a model without tool calling breaks an agent in ways that look like agent bugs.

LiteLLM's repository contains an `enterprise/` directory under a commercial licence. Kumoren is fully
open source ([ADR-0021](0021-fully-open-source.md)) and may use only the MIT-licensed core.

## Decision

1. **Endpoint registry in the hub.** Platform admins register OpenAI-compatible endpoints (name,
   `base_url` over HTTPS, key in the gateway secret, locality, allowed teams, limits, CA from the
   installation bundle) and the models behind them with prices. Teams may register their own key
   as an endpoint restricted to the team. That is the v1 form of bring-your-own-key. The registry
   lives in the hub database; the gateway pulls it.
2. **Capability probes.** At registration, daily, on demand and on a change of the upstream model
   fingerprint, fixed probes test chat, streaming, usage in streams, tool calling **with** a tool
   round trip, parallel tool calls and JSON mode. A model is usable for conversations only with
   tool calling. Health probes run every 60 s. Health informs users and alerts. It never reroutes
   a turn.
3. **No default model.** A conversation has no model until the user picks one. Until then the hub
   accepts no input for it (`409 model_not_selected`), and nothing is sent anywhere. The selectable
   list is the intersection of enabled and capable models, the team policy, the agent profile and,
   for team and service agents, the caller's rights. No values key, migration or seed creates a
   default. Platform functions that need a model (for example the knowledge summariser) use a model
   named per function in values. When none is named, the function is off. This is configuration,
   not a default offered to users.
4. **Explicit switch, explicit fallback.** A switch applies from the next turn and must confirm
   capability differences (`412` until confirmed). Fallback is off unless the user names one
   fallback model for the conversation, and a team policy may forbid it. Every fallback is shown
   ("answered by X because Y failed") and recorded. Background runs whose model is gone are
   `skipped` with `model_unavailable`; nothing is substituted.
5. **Mandatory gateway in the company profile.** The values schema rejects disabling it. The only
   replacement is an external gateway implementing the same hook contract and passing the gateway
   conformance suite. The runtime's only model setting is the gateway URL and it holds no provider
   key. NetworkPolicies allow egress to model endpoints from gateway pods only. Single-node mode
   keeps the gateway as a Compose service. Main, retry, compression-helper and child model requests
   each carry the selected model claim and use this route; an independent auxiliary route is
   disabled. Fallback is only the explicit per-conversation fallback of decision 4, never an
   unconfigured route.
6. **No bypass on failure.** If the gateway or the hub's reservation endpoint is unavailable,
   requests fail with `503`. Nothing goes upstream without a reservation.
7. **Gateway = LiteLLM MIT core + Kumoren hook.** The hook uses LiteLLM's public extension points
   (custom auth, pre-call, streaming iterator, success and failure callbacks). It verifies the
   turn or job token and enforces the model claim `mdl`. It reserves and settles with the hub,
   counts streamed output, enforces the per-turn fuse and adds route headers. LiteLLM runs without
   its own spend database. The build fails if any file of `enterprise/` is in the image. If the
   pinned MIT core lacks a needed extension point, the hook becomes a small own proxy in front of
   LiteLLM with the same contract.
8. **Reservation and settlement by `request_id`.** Each attempt sent upstream gets
   `req_<uuidv7>`. Before sending, the hook reserves an estimate (input tokens plus `max_tokens`)
   from the turn, call or job hold, and the hub may clamp `max_tokens`. After the attempt it
   settles idempotently by `request_id`:
   - completed → actual usage;
   - `429` → wait per `Retry-After` up to 60 s under the same id, then `rejected_busy` at zero;
   - failure before the first byte → zero;
   - broken stream or client abort → input plus output counted up to the break;
   - lost by the gateway → `expired`, charged at the full reservation until a late settlement
     replaces it.
9. **Holds make limits hard.** A turn opens a hold before dispatch. A running turn draws only from
   its hold, so a team at its hard limit stops new turns while running ones finish within money
   already held. A delegated call opens one call hold against the root human payer, and each hop's
   hold is carved out of it, so a chain never exceeds its `max_cost`. Every usage row carries chain
   ids and the payer.
10. **Actual route in the audit.** Every response carries `x-kumoren-request-id`,
    `x-kumoren-model-actual`, `x-kumoren-route` and, if used, `x-kumoren-fallback`. Usage rows
    store `model_requested`, `model_actual`, route, payer and status. The audit keeps the route
    with the turn. A route not in the registry or a model that differs from the claim fails the
    turn; the gateway accounts for the actual route of every main, retry, helper and child request.

The full contract is in [../spec/10-models-and-compute.md](../spec/10-models-and-compute.md),
sections 10.2–10.9. The network side is in
[../spec/11-company-infrastructure.md#113-ports-and-permissions-matrix](../spec/11-company-infrastructure.md#113-ports-and-permissions-matrix).

## Rejected alternatives

- **A default model chosen by the operator.** Owner decision 7 rejects it. It hides which model
  answered and makes capability mismatches look like agent bugs.
- **Automatic fallback to any healthy model.** This is the same problem at failure time, and it
  also changes cost without consent.
- **Direct route from agents when the gateway is down ("fail open").** It removes the hard limit
  exactly when the system is degraded, and it puts provider keys into pods.
- **Counting usage after the fact from provider bills or logs.** It is too late to stop a turn, and
  concurrent turns overshoot.
- **LiteLLM's own budgets, virtual keys and spend database.** These would be a second source of
  truth beside the hub's quotas. Parts of the related features are in `enterprise/`.
- **An own gateway from scratch.** Provider adapters, streaming quirks and tokenizers are what
  LiteLLM already maintains. We keep only the policy hook as our code.

## Consequences

- A new user's first action in a conversation is choosing a model. The UI makes it one click
  (screen `04-model-select`). Onboarding and the pilot inventory must list which endpoints the
  pilot team registers.
- Every model request costs a reservation round trip to the hub (target p95 below 20 ms in the
  performance chapter), and a hub outage stops model traffic.
- A gateway crash charges the full reservation until a settlement replaces it. Admins can credit
  flagged rows.
- Companies with their own gateway must implement and pass the conformance suite to replace ours.
- Platform functions stay off until an admin names their model. This is visible on the admin
  screen.

## Verification

1. No values file, migration or seed creates a default model. A new conversation refuses input with
   `model_not_selected` until a model is chosen.
2. With the gateway pods scaled to zero, model requests fail with `503`. A probe pod cannot reach
   any model endpoint directly (`PO-NET-01`).
3. Under 50 concurrent turns of one team at its hard limit, settled spend never exceeds the limit.
4. A provider `429` for 30 s, then success, gives one `request_id` and one settlement. A `429`
   beyond the wait settles `rejected_busy` at zero.
5. A stream cut after 200 tokens settles `stream_broken` with the counted tokens. A gateway pod
   killed mid-stream settles `expired` at the full reservation, and a late settlement replaces it.
6. In a chain A→B→C, all usage rows carry the chain ids and are charged to the root payer, and the
   chain total stays within `max_cost`.
7. A model whose tool round trip fails is not selectable for conversations. Conversations already
   using it get `unsupported_capability`, and no other model is chosen.
8. The gateway image contains no file of LiteLLM's `enterprise/` directory.
9. Usage rows and audit rows carry `request_id`, `model_requested`, `model_actual`, route, payer and
   status.
10. A helper, retry, child request or unconfigured fallback with no matching `mdl` is refused before
    dispatch; a mismatched actual route fails the turn and is visible in the audit.

## Would change it

An owner decision to allow defaults for specific populations (for example service agents created
by an admin). Wide upstream support for server-side budget enforcement with idempotent
reservations. A licence change of LiteLLM's core.
