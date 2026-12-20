# ADR-0010: Frontend: Lustre (Gleam), React only as an exit

Status: superseded by [ADR-0018](0018-hub-and-ui-elixir-liveview.md) on 20 December 2026: the UI became Phoenix LiveView, itself superseded the same day by [ADR-0036](0036-web-ui-vue-nuxt-pinia.md): the UI is a separate Vue 3/Nuxt/Pinia SPA.
Earlier: proposed (December 2026); revised 20 December 2026 (was: TypeScript + React).

## Context
The UI needs token-by-token streaming chat, artifact previews, tool, job and
trace viewers, admin tables, policy and role matrices, accessibility. The
project owner asked why the stack mixes languages when Gleam covers the web
too. For three engineers, one language for hub and UI removes an API-type
generation pipeline and a second toolchain. Independent review (Google AI Mode)
named the frontend as the one part of the platform where a Gleam rewrite is
plausible for a small team.

## Decision
- Web UI in **Lustre** (`lustre` 5.8.0), compiled to JavaScript, sharing domain
  types with the hub. Chat streaming and live job logs use Lustre server
  components over WebSocket from the hub.
- Heavy widgets that Gleam has no equivalent for (code editor, diff viewer,
  charts) are embedded as existing JavaScript web components behind a typed
  FFI wrapper, not rewritten.
- Accessibility and keyboard checks are part of UI review.

## Rejected
- TypeScript + React (previous decision): richest component ecosystem, but a
  second language, toolchain and API-type generation for a three-person team.
  It remains the exit if the first two dense admin or observability screens
  cost more than about twice their estimate in Lustre.
- HTMX: weak for rich client state and streaming views.
- SvelteKit: a second language with a smaller contributor pool than React.

## Consequences
- One language for hub, runner and UI; API types are shared, not generated.
- Smaller pool of ready-made UI components; tables, forms and layout primitives
  are built in-house once.
- Web components keep the door open to reuse JavaScript widgets where needed.
