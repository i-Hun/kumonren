# ADR-0036: Web UI as a separate SPA on Vue 3, Nuxt and Pinia

Status: superseded by [ADR-0048](0048-server-rendered-lustre.md). Accepted 2026-12-20; replaced the UI part of [ADR-0018](0018-hub-gleam-otp.md).

## Context
Dense screens need client code anyway; the owner chose Vue.js, Nuxt and Pinia.

## Decision
- `kumoren-ui`: TypeScript, Vue 3, Nuxt SPA (`ssr: false`), Pinia, Nuxt UI; served same-origin.
- `openapi.yaml` alone defines `/api/v1`; generated client.
- Read-only SSE; mutations are HTTP with CSRF and `Idempotency-Key`.
- Tokens stay in the hub; no optimistic governed actions; strict CSP.
- Rules: [§17](https://github.com/i-Hun/kumoren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/17-web-ui.md).

## Consequences
- Two toolchains; API-first.
