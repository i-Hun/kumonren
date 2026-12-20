# ADR-0036: Web UI as a separate SPA on Vue 3, Nuxt and Pinia

Status: accepted (20 December 2026). Owner decision: "UI on Vue.js, Nuxt, Pinia". Supersedes the
earlier UI proposal in [ADR-0018](0018-hub-and-ui-elixir-liveview.md). The backend is Gleam/OTP.
Specification: [chapter 17](../spec/17-web-ui.md). Supports the closure of review B14 (one
approval card, first valid write wins) by keeping approval answers on the HTTP API only.

## Context
A server-rendered UI would still need client widgets for diffs, editing, large tables and charts.
The comparison in
[references, section 3](../references.md#3-hub-and-ui-stack-candidates) rated Vue 3/Nuxt highest
for UI components and rejected it only because it adds TypeScript and an OpenAPI contract. The
owner decided on 20 December 2026 that the UI is built on Vue.js, Nuxt and Pinia. Reasons recorded
with the decision:

- the densest screens (steward diff, job logs, audit and usage tables, chat with tool blocks) are
  exactly where server rendering needs client code anyway, so the "one language" benefit was partial;
- UI operations need a public contract shared with authorized adapters, clients and tests,
  so a complete public API is needed regardless; a separate SPA forces API-first discipline;
- the hiring pool and coding-assistant accuracy are strongest for TypeScript and Vue;
- a static SPA keeps per-tab server memory out of the hub; the hub holds one event stream per tab for
  events only, not the rendered UI state.

Dependency candidates and licences: [§17.2](../spec/17-web-ui.md#172-building-blocks-and-provenance). Verify exact versions and licences against the release lockfile and SBOM.

## Decision
- The web UI is `kumoren-ui`: a separate codebase in **TypeScript** on **Vue 3**, **Nuxt** in SPA
  mode (`ssr: false`, built with `nuxi generate`) and **Pinia**, with the **Nuxt UI** component
  library. Compatibility follows ADR-0037, not equal version numbers.
- Delivery: static assets in a pinned `kumoren-ui` image; by default an init container of the hub
  pod copies them into a shared volume and the hub serves them (ADR-0037, so hub and UI release
  independently); optionally a separate static container behind the same ingress host. UI and hub always share one origin.
- Contract: `kumoren-hub/contracts/openapi.yaml` alone defines `/api/v1`. Hub CI verifies
  the generated JSON, served schema and digest; the UI pins that asset and generates types and client (openapi-typescript,
  openapi-fetch). No hand-written API types. Breaking changes inside v1 are blocked by `oasdiff`
  in hub CI. Hub R supports UI R and R−1; UI R works against hub R and R−1.
- Live updates: **read-only SSE over Wisp/Mist**. Multiplex authorised topics on one stream
  per tab. Reconnect with per-topic `after_seq` cursors, deduplicate replay and refetch
  authoritative state on `resync_required` or `lagged`. Recheck access on subscription and
  replay; end delivery on revocation. Every mutation, including an approval answer, is an
  HTTP request with CSRF token and `Idempotency-Key`, never an event replay.
- Sessions: backend-for-frontend. The hub runs the OIDC code flow and keeps IdP tokens; the browser
  holds only an `HttpOnly`, `Secure`, `SameSite=Lax` session cookie and a CSRF token in memory.
- State: the hub is the source of truth; Pinia holds view state and a cache invalidated by events.
  Optimistic updates are forbidden for approvals, grants, spend, quotas, budgets, model choice,
  membership and other governed actions.
- Untrusted content is rendered through markdown-it (raw HTML off) and DOMPurify in one component;
  strict CSP without `'unsafe-eval'` or inline scripts other than build-time hashes. Ship and roll back the CSP manifest
  with its exact assets in either delivery mode ([§17.12](../spec/17-web-ui.md#1712-security-of-rendered-content)).

## Rejected alternatives
- **Rendering the UI in the hub**: the heavy widgets still need client code, and a process
  per tab would hold UI state in the hub. A separate SPA keeps the public API complete.
- **React with Next.js**: the richest ecosystem, but Next.js is built around server rendering and
  server components, which an internal console behind SSO does not need and which would add a
  Node.js server to the install; the owner chose Vue.
- **Svelte with SvelteKit**: small bundles and a good developer experience, but a smaller component
  and accessibility-primitive ecosystem than Vue with Nuxt UI, and a smaller hiring pool.
- **Bidirectional sockets for events**: no application writes belong on this path. A shared
  SSE stream avoids a connection per topic; cursors travel over HTTP
  ([chapter 17](../spec/17-web-ui.md#1751-choice-multiplexed-sse)).
- **Nuxt with server-side rendering**: adds a Node.js server process to every install for no gain
  in an authenticated internal tool.
- **Tokens in the browser** (OIDC in the SPA with PKCE and tokens in storage): exposes tokens to XSS
  from rendered model and tool output; BFF keeps them in the hub.

## Consequences
- Two codebases and toolchains: Gleam for the hub, TypeScript for the UI, each with its own CI,
  lockfile and dependency upgrades. The team needs Vue and TypeScript review skills.
- API-first: every screen operation exists in `/api/v1` with an OpenAPI description before the UI
  uses it; channel, client and principal restrictions still apply.
- The OpenAPI document becomes a release artefact; contract drift is a CI failure, not a runtime
  surprise. The compatibility window must be tested (UI R × hub R−1 and the reverse).
- Ingress must stream SSE without buffering and tolerate idle periods between heartbeats.
- ADR-0018's three-day slice is re-scoped to backend concerns: OIDC, pod watch, token stream over
  SSE, reconnect restoring state without re-sending an approval, 5,000 log lines
  streaming. Diff view, 500-row table and rendering checks move to the UI test suite (chapter 17,
  section 17.11).
- New provenance rows (chapter 3): Vue, Nuxt, Pinia, Nuxt UI, Reka UI, TypeScript, TanStack Virtual,
  openapi-typescript, CodeMirror merge, markdown-it, DOMPurify, Nuxt i18n, Vitest,
  Nuxt test utils, Playwright, axe-core, oasdiff.
- The mockups in `docs/spec/mockups/` show layout only; they are implemented with Nuxt UI components.

## Verification
- UI CI: `vue-tsc` strict, Vitest, generated types equal to the committed OpenAPI document, size
  budget, axe-core in Playwright.
- Hub CI: verify JSON against YAML and test controller conformance; `oasdiff breaking` against the previous
  minor release passes.
- Compatibility smoke: UI R × hub R, UI R × hub R−1, UI R−1 × hub R.
- End-to-end: SSE disconnect during a token stream and a pending approval; the stream resumes without
  gaps or duplicates and audit shows exactly one approval answer.
- Volume: 5,000 log lines, a 500-row table and a 2,000-line diff meet the targets of chapter 17,
  section 17.5.5.
- Security: no tokens in browser storage after a full journey; mutations without CSRF token
  rejected; CSP without `'unsafe-eval'`; sanitisation corpus passes.
