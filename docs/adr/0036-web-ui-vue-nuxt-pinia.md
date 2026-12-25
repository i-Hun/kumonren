# ADR-0036: Web UI as a separate SPA on Vue 3, Nuxt and Pinia

Status: accepted 2026-12-20, confirmed by the owner 2026-12-24. Replaces the UI part of [ADR-0018](0018-hub-gleam-otp.md).

## Context
The product needs a chat with live replies and images, skill screens and a team board. Dense, live screens need client code anyway, and ready-made components save work. The owner chose Vue.js, Nuxt and Pinia.

## Decision
- `kumonren-ui`: TypeScript, Vue 3, Nuxt SPA (`ssr: false`), Pinia, Nuxt UI. It lives in this repository ([ADR-0040](0040-one-repository-gleam-only.md)) and is served from the origin of the hub.
- [`openapi.json`](../openapi.json) alone defines `/api/v1`; the client is generated from it.
- Event streams are read-only; mutations are HTTP with a form key against CSRF and an idempotency key.
- The hub decides about rights, money and approvals. The UI shows its decisions and never an action as done before the hub confirms it.
- A person signs in once. The hub sets a new HttpOnly, SameSite=Lax cookie and its form key at every sign-in, and rejects sessions that are over and mutations without the matching key. Sessions live in the database ([ADR-0022](0022-background-start-check-and-revocation.md)). Tokens stay in the hub. HTTPS is required outside loopback.
- A strict content security policy: scripts and styles only from our origin. Responses with data of a person are not cached. Text of a model is shown as text, never as HTML.

## Alternatives
- **Pages rendered by the hub.** One language and one build, but live updates, tables and the board would be our own work.

## Consequences
- Two toolchains and a second build in CI.
- Every screen needs its operation in `/api/v1` first. The API takes the session of a browser besides the bearer token of the local user.
- The hub serves the built SPA under `/app/` and renders no pages. Old bookmarks redirect to the corresponding screen.
- The image sets `KUMONREN_UI_DIR=/ui`. A configured directory must contain a readable `index.html` or the hub will not start. From source, point it at `kumonren-ui/.output/public` after `pnpm build`, or leave it unset for API-only use. Without it, `/app/` and old bookmarks such as `/` return 404.
