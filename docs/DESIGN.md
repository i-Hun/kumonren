# Design canon — `kumoren-ui`

Status: 20–21 December 2026. No UI code exists (`prototypes/delegation-handoff/` is
backend-only). This file maps decisions to their owner, [chapter 17](spec/17-web-ui.md); it
invents **no** token system. [Mockups](spec/mockups/) only illustrate
([§17.3](spec/17-web-ui.md#173-application-shape-and-screens)).

## 1. Decided

| Area | Decision | Owner |
|---|---|---|
| Client shape | Separate SPA `kumoren-ui`, Nuxt `ssr: false`, static files, no Node.js in production | §17.3, [§17.13](spec/17-web-ui.md#1713-build-and-delivery), [ADR-0036](adr/0036-web-ui-vue-nuxt-pinia.md) |
| Authority | None: renders hub responses, hides/disables controls per hub permissions; no private endpoint — needs go to public OpenAPI first | [§17.1](spec/17-web-ui.md#171-role-of-kumoren-ui) |
| Components | Nuxt UI 4 on Reka UI; own approval card, log view, board, chain view, `SafeMarkdown` | [§17.2](spec/17-web-ui.md#172-building-blocks-and-provenance), §17.3, §17.9 |
| Screens and routes | 24 mockups `01-login` … `24-workspace` (HTML, PNG); route/component table in §17.3; behaviour owned by the chapter embedding each mockup | §17.3 |
| Client state | Pinia stores `session`, `cache`, `streams`, `pending`, `ui`; hub is truth; optimistic only for view state, chat echo; event-driven invalidation | [§17.8](spec/17-web-ui.md#178-state-boundary) |
| Live updates and errors | Multiplexed SSE, resume, bounded reconnect; HTTP snapshots on entry; loading, empty, error/denied, recovery states per the table | [§17.5](spec/17-web-ui.md#175-event-stream), [§17.7](spec/17-web-ui.md#177-error-loading-and-offline-states) |
| Accessibility | WCAG 2.2 AA; text labels besides colour; contrast 4.5:1 in both colour modes; focus trap in approval modal; `aria-live="polite"` for streaming; axe-core in every e2e test | [§17.9](spec/17-web-ui.md#179-accessibility) |
| Internationalisation | User-visible strings in `@nuxtjs/i18n` catalogues; English in v1; `Intl` for dates, numbers, currency | [§17.10](spec/17-web-ui.md#1710-internationalisation) |
| Untrusted content | markdown-it `html: false`, then DOMPurify, only via `SafeMarkdown`; logs, tool output as plain text; artifacts as attachments; CSP | [§17.12](spec/17-web-ui.md#1712-security-of-rendered-content) |

## 2. Visual language and tokens

Mockup-only, not a token contract ("The mockup CSS (`kumoren.css`) is not shipped", §17.3):
[`spec/mockups/kumoren.css`](spec/mockups/kumoren.css), 83 lines. Variables (`:1–2`):
background, panel, line, text, muted, brand, brand-soft; status ok, warn, err, info with soft
backgrounds; Inter/Segoe UI/Roboto/Helvetica/Arial 14 px; JetBrains Mono/Menlo/Consolas. Layout:
232 px sidebar with grouped navigation, main panel, cards, tables, badges, board (`.board` /
`.col`) for screen 09, focus ring, narrow-width layout.

Decided instead: Nuxt UI 4 colour mode and theme, no Kumoren token file (§17.2); binding: contrast 4.5:1 in both modes, text labels next to colour, `prefers-reduced-motion` (§17.9).
**No** `design-guard`, no token naming scheme; a token system, palette or type scale needs a
separate card adding a spec section and mockups first.

## 3. What is not checked by a machine

No UI code, so no [§17.11](spec/17-web-ui.md#1711-testing) check runs: `vue-tsc` strict, Vitest
unit/component/sanitisation corpus, Playwright journeys, axe-core, `oasdiff`. Mockups are not tests. No design-guard script ([ENGINEERING.md](ENGINEERING.md)).

## 4. Where to change

Change the owning chapter 17 section (and ADR if the decision changes), then the mockup. This
file only keeps the map accurate.

## 5. Slice versus product UI

No screens in the slice. Its Exchange read surfaces (`list_view`, `counts_view`,
`events_view`, `stream_view`, `card_view`, `range_view`,
`prototypes/delegation-handoff/src/exchange.gleam:111–149`) are the backend form of the
board/list/SSE contracts. Private Planner steps (`planner.step`, audience `planner`) are never
shown to the caller or the public board ([README](../prototypes/delegation-handoff/README.md)).
