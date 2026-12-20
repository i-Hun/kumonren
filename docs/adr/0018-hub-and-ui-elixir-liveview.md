# ADR-0018: Hub and UI in Elixir: Phoenix LiveView, Oban, Ecto

Status: proposed (20 December 2026). Supersedes [ADR-0002](0002-language-gleam-on-beam.md)
(Gleam) and [ADR-0010](0010-frontend-lustre.md) (Lustre). Comparison:
[references.md, section 3](../references.md#3-hub-and-ui-stack-candidates).

**Superseded in part by [ADR-0036](0036-web-ui-vue-nuxt-pinia.md) (UI), 20 December 2026.** The
web UI is the separate SPA `kumoren-ui` on Vue 3, Nuxt and Pinia (owner decision). Everything below
about Phoenix LiveView, JS hooks and the rejection of Vue/Nuxt and React is history. The backend part
(Elixir hub, Phoenix for the API and channels, Ecto, Oban, `k8s`, `oidcc`) stays proposed and
conditional on the slice, which is re-scoped to backend concerns: OIDC login, pod watch, token stream
over the event channel, reconnect restoring state without re-sending an approval, and 5,000 log lines
streaming. UI checks (diff view, 500-row table, rendering) move to the SPA test suite
([chapter 17](../spec/17-web-ui.md#1711-testing)).

## Context
The project owner doubted the Lustre frontend ("maybe I went too far; maybe
plain Vue/Nuxt") and wants one language across the stack if possible. External
review proposed switching the hub to Elixir with Phoenix LiveView while keeping
BEAM and the architecture. The owner then asked to add a fourth candidate: an
Elixir shell (LiveView, Oban, Ecto, Kubernetes and OIDC clients) with a Gleam
domain core (policies, turn state, quotas) through `mix_gleam`, and to price
two languages in one repository and the `@external` seam.

Facts (hex.pm, GitHub, 20 December 2026): Elixir 1.20 (June 2026) infers types
for all language constructs; Phoenix 1.8.19; `phoenix_live_view` 1.2.18; Oban
2.24.3 on PostgreSQL; `ecto_sql` 3.15.0; `k8s` 2.8.0 with watches; `oidcc`
3.9.2; `opentelemetry` 1.7.0. Gleam 1.19.2 has no Kubernetes client and no
native OIDC/OTel libraries. `mix_gleam` 0.6.2 is from 2023-11-16, code last
changed in February 2024, with open issues on `mix release` (#42), a default
Phoenix project failing to compile `gleam_stdlib` (#44) and Ecto migration
generation (#40).

## Decision
- Hub, compute runner and installer are one **Elixir** release (OTP
  application, supervision trees, one process per active agent as before).
- Web UI in **Phoenix LiveView** inside the hub; heavy widgets (diff viewer,
  code editor, charts, large virtualized tables) as JavaScript hooks around
  existing libraries.
- Jobs, schedules and the compute queue on **Oban** (Apache-2.0, open-source
  edition only) over the same PostgreSQL; database access through **Ecto**.
- Kubernetes through `k8s`, OIDC through `oidcc`, telemetry through
  `opentelemetry`.
- One language for everything we write on the control plane; Python only in
  `kumoren-runtime` next to Hermes.
- A three-day vertical slice in the first spike confirms the choice (OIDC
  login, a stream of 50 tokens, a log tail, a table with a filter, a modal, a
  pod watch). Beyond wall-clock time it records glue code, recovery after a
  dropped WebSocket, the edit-reload loop, browser and server memory with 5,000
  log lines and a 500-row table, and how often coding assistants produce wrong
  code. The decision is reopened only if LiveView takes more than 1.5× the
  estimate on the dense table and the diff view.

## Rejected
- **Gleam + Lustre** (previous decision): every mature library we need is
  Erlang or Elixir behind untyped FFI; own queue instead of Oban; small UI
  ecosystem; the smallest hiring pool.
- **Gleam hub + Vue 3 / Nuxt 4**: best UI component ecosystem, but a second
  language, toolchain and an OpenAPI contract for three engineers, against the
  owner's one-language wish; an internal tool behind SSO gains nothing from
  SSR.
- **Go**: no actor model; locks instead of mailboxes for thousands of sessions.
- **Python** for the hub: poor fit for thousands of long-lived sessions next to
  CPU-heavy agent work.
- **TypeScript + React** UI: same objection as Vue (a second language and
  toolchain); richest ecosystem, but not needed for an internal console.
- **Elixir shell + Gleam core**: two compilers, language servers, test runners
  and CI toolchains; reviewers fluent in both; an unmaintained build bridge
  with open release and Phoenix issues; at `@external` Gleam custom types
  become tagged tuples or atoms (adding a field silently changes the shape),
  `Option` is not `nil`, Elixir structs need decoders and exceptions cross into
  code without `try`. Elixir 1.20's inference covers most of what the Gleam core
  would add. If a typed core is wanted later, it is a pure state machine
  compiled separately with `gleam build`, never `mix_gleam`.

## Consequences
- `SKIP LOCKED` queue code is replaced by Oban; scheduling, retries, uniqueness
  and pruning come with it.
- No API type generation between hub and UI; the public REST API stays the
  automation surface and is documented with OpenAPI.
- LiveView needs a WebSocket per open UI tab and round-trips for UI state;
  latency-sensitive interactions use client-side `JS` commands.
- ADR-0014's "second runtime" becomes a BEAM-native agent loop in Elixir.
