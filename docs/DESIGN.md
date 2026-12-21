# Design canon — `kumoren-ui`

Status: decisions as specified on 20–21 December 2026. No UI code exists in this repository
yet (`prototypes/delegation-handoff/` is backend-only), so this file records the design decisions and points to
their owner — [chapter 17](spec/17-web-ui.md) — and does **not** invent a token system.
The mockups in [`spec/mockups/`](spec/mockups/) are illustrations; their CSS is not shipped
([§17.3](spec/17-web-ui.md#173-application-shape-and-screens)).

## 1. Decided

| Area | Decision | Owner |
|---|---|---|
| Client shape | Separate SPA `kumoren-ui`, Nuxt `ssr: false`, generated static files, no Node.js in production | [§17.3](spec/17-web-ui.md#173-application-shape-and-screens), [§17.13](spec/17-web-ui.md#1713-build-and-delivery), [ADR-0036](adr/0036-web-ui-vue-nuxt-pinia.md) |
| Authority | The UI holds none: it renders what the hub returns, hides or disables controls from the hub's permission list; no private endpoint — if the UI needs something, it goes to the public OpenAPI first | [§17.1](spec/17-web-ui.md#171-role-of-kumoren-ui) |
| Components | Nuxt UI 4 components on Reka UI primitives; own components for the approval card, log view, board, chain view and `SafeMarkdown` | [§17.2](spec/17-web-ui.md#172-building-blocks-and-provenance), [§17.3](spec/17-web-ui.md#173-application-shape-and-screens), [§17.9](spec/17-web-ui.md#179-accessibility) |
| Screens and routes | 24 mockups `01-login` … `24-workspace` (HTML and PNG in `spec/mockups/`); route and component table is [§17.3](spec/17-web-ui.md#173-application-shape-and-screens); screen behaviour is owned by the chapter that embeds each mockup | [§17.3](spec/17-web-ui.md#173-application-shape-and-screens) |
| Client state | Pinia stores `session`, `cache`, `streams`, `pending`, `ui`; hub is the source of truth; optimistic updates only for view state and the chat echo; invalidation is event-driven | [§17.8](spec/17-web-ui.md#178-state-boundary) |
| Live updates and errors | Multiplexed SSE with resume and bounded reconnect; HTTP snapshots on entry; loading, empty, error/denied and recovery states per the table | [§17.5](spec/17-web-ui.md#175-event-stream), [§17.7](spec/17-web-ui.md#177-error-loading-and-offline-states) |
| Accessibility | WCAG 2.2 level AA; text labels in addition to colour; contrast 4.5:1 in both colour modes; focus trap in the approval modal; `aria-live="polite"` for streaming; axe-core in every e2e test | [§17.9](spec/17-web-ui.md#179-accessibility) |
| Internationalisation | All user-visible strings in message catalogues via `@nuxtjs/i18n`; English ships in v1; `Intl` for dates, numbers and currency | [§17.10](spec/17-web-ui.md#1710-internationalisation) |
| Untrusted content | Markdown through markdown-it with `html: false` then DOMPurify, inserted only via `SafeMarkdown`; logs and tool output as plain text; artifacts as attachments; CSP in [§17.12](spec/17-web-ui.md#1712-security-of-rendered-content) | [§17.12](spec/17-web-ui.md#1712-security-of-rendered-content) |

## 2. Visual language and tokens

What exists today:

- Mockup CSS [`spec/mockups/kumoren.css`](spec/mockups/kumoren.css) — 83 lines, shared by
  the screen mockups. It is **mockup-only** and is not a design-token contract
  ([§17.3](spec/17-web-ui.md#173-application-shape-and-screens): "The mockup CSS
  (`kumoren.css`) is not shipped").
- Illustrative variables in `kumoren.css:1–2`: background, panel, line, text, muted,
  brand and brand-soft; status sets ok, warn, err, info, each with a soft background;
  font stack Inter/Segoe UI/Roboto/Helvetica/Arial at 14 px; monospace stack
  JetBrains Mono/Menlo/Consolas.
- Mockup layout: left sidebar (232 px in the mockup) with grouped navigation, main panel,
  cards, tables, badges, a column board (`.board` / `.col`) for screen 09, a focus ring, a
  narrow-width layout. These are illustration; behaviour and components are owned by
  [§17.3](spec/17-web-ui.md#173-application-shape-and-screens).

What is decided instead of a custom token set:

- Components come from Nuxt UI 4; colour mode and theme are Nuxt UI's, not a Kumoren token
  file ([§17.2](spec/17-web-ui.md#172-building-blocks-and-provenance)). The binding
  visual requirements are contrast 4.5:1 in both colour modes, text labels next to colour
  and `prefers-reduced-motion` support ([§17.9](spec/17-web-ui.md#179-accessibility)).
- There is **no** `design-guard` and no token naming scheme yet. A token system, palette
  or typography scale is not decided by this file; if the project needs one, it is a
  separate card that adds a specification section and mockups first.

## 3. What is not checked by a machine

No UI code exists, so none of the [§17.11](spec/17-web-ui.md#1711-testing) checks run today:
`vue-tsc` strict, Vitest unit/component/sanitisation corpus, Playwright journeys, axe-core
accessibility, `oasdiff` breaking-change check. The mockup HTML files are static
illustrations, not tests. No design-guard script exists
([ENGINEERING.md](ENGINEERING.md), "What is NOT checked by a machine").

## 4. Where to change

- Screen behaviour, routes, stores, SSE topics, error states, accessibility and content
  rendering: change the owning section of [chapter 17](spec/17-web-ui.md) (and the ADR if
  the decision changes), then the mockup that illustrates it.
- This file changes only to keep the map above accurate; it does not carry a second copy
  of the tables.

## 5. Slice versus product UI

The handoff slice has no screens. Its Exchange read surfaces (`list_view`, `counts_view`,
`events_view`, `stream_view`, `card_view`, `range_view` in `prototypes/delegation-handoff/src/exchange.gleam:111–149`)
are the backend form of the board/list/SSE contracts, not UI design. Private Planner steps
(`planner.step` events, audience `planner`) are never shown to the caller or the public
board ([prototypes/delegation-handoff/README.md](../prototypes/delegation-handoff/README.md),
[§17.3](spec/17-web-ui.md#173-application-shape-and-screens)).
