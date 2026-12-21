# ADR-0036: Web UI as a separate SPA on Vue 3, Nuxt and Pinia

Status: accepted (20 December 2026). Supersedes the UI part of
[ADR-0018](0018-hub-and-ui-elixir-liveview.md).

## Context
Dense screens need client code anyway. The owner chose Vue.js, Nuxt and Pinia.

## Decision
- `kumoren-ui`: TypeScript, Vue 3, Nuxt SPA (`ssr: false`), Pinia, Nuxt UI; served same-origin.
- `openapi.yaml` alone defines `/api/v1`; generated client.
- Read-only SSE; mutations are HTTP with CSRF and `Idempotency-Key`.
- Tokens stay in the hub; no optimistic governed actions; strict CSP.
- Rules: [chapter 17](../spec/17-web-ui.md).

## Consequences
- Two toolchains; API-first.
