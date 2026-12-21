# Design canon — `kumoren-ui`

No UI code (`prototypes/delegation-handoff/` is backend-only). Owner: [chapter 17](spec/17-web-ui.md); this map invents **no**
token system. [Mockups](spec/mockups/) illustrate ([§17.3](spec/17-web-ui.md#173-application-shape-and-screens)).

## 1. Decided

- [§17.1](spec/17-web-ui.md#171-role-of-kumoren-ui): no authority; renders hub responses, hides controls per hub permissions; no private endpoint.
- §17.3, [§17.13](spec/17-web-ui.md#1713-build-and-delivery), [ADR-0036](adr/0036-web-ui-vue-nuxt-pinia.md): SPA `kumoren-ui`, Nuxt `ssr: false`, static files, no Node.js in production; 24 mockups `01-login` … `24-workspace`; behaviour owned by the embedding chapter.
- [§17.2](spec/17-web-ui.md#172-building-blocks-and-provenance): Nuxt UI 4 on Reka UI; own approval card, log view, board, chain view, `SafeMarkdown`.
- [§17.8](spec/17-web-ui.md#178-state-boundary): Pinia `session`/`cache`/`streams`/`pending`/`ui`; hub is truth; optimistic only for view state, chat echo.
- [§17.5](spec/17-web-ui.md#175-event-stream), [§17.7](spec/17-web-ui.md#177-error-loading-and-offline-states): multiplexed SSE, resume, bounded reconnect; loading/empty/error/denied/recovery states.
- [§17.9](spec/17-web-ui.md#179-accessibility): WCAG 2.2 AA, contrast 4.5:1 both modes, approval-modal focus trap, `aria-live="polite"`, axe-core in every e2e test.
- [§17.10](spec/17-web-ui.md#1710-internationalisation): `@nuxtjs/i18n`, English in v1, `Intl` formatting.
- [§17.12](spec/17-web-ui.md#1712-security-of-rendered-content): markdown-it `html: false` + DOMPurify only via `SafeMarkdown`; logs as text; artifacts as attachments; CSP.

## 2. Visual language and tokens

[`spec/mockups/kumoren.css`](spec/mockups/kumoren.css) is mockup-only, unshipped (§17.3):
its variables (`:1–2`) and layout (`.board`/`.col`) are no contract.
Binding: Nuxt UI 4 theme, no Kumoren token file (§17.2); text labels besides colour,
`prefers-reduced-motion` (§17.9). **No** `design-guard` or token naming; a token system, palette
or type scale needs a spec section and mockups first.

## 3. What is not checked by a machine

No [§17.11](spec/17-web-ui.md#1711-testing) check runs (`vue-tsc` strict, Vitest
incl. sanitisation corpus, Playwright, axe-core, `oasdiff`); mockups aren't tests.

## 4. Where to change

Chapter 17 (ADR if the decision changes), then mockup, then this map.

## 5. Slice versus product UI

No screens in the slice. Exchange views `list_view`, `counts_view`, `events_view`,
`stream_view`, `card_view`, `range_view` (`prototypes/delegation-handoff/src/exchange.gleam:111–149`)
back board/list/SSE. Private Planner steps (`planner.step`, audience `planner`) never reach the
caller or public board ([README](../prototypes/delegation-handoff/README.md)).
