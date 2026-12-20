# ADR-0010: Frontend: TypeScript + React, not Lustre

Status: proposed (December 2026)

## Context
The UI needs token-by-token streaming chat, artifact previews, tool and trace
viewers, admin tables, policy and role matrices, accessibility.

## Decision
TypeScript + React for the web UI. API types are generated from the hub's
schema to avoid drift.

## Rejected
- Lustre (Gleam, `lustre` 5.8.0): attractive shared types and server
  components, but a small component ecosystem; dense admin and observability
  screens would be built from scratch. Revisit for small embedded views if the
  hub team wants them.
- HTMX: weak for rich client state and streaming views.
- SvelteKit: good DX, smaller contributor pool than React.
