# 17. Web UI (`kumoren-ui`)

## 17.1 Role of `kumoren-ui`

- The hub owns identity, state, authorization, approvals and quota; the UI holds no authority and uses only the public `/api/v1` (no private endpoints).
- Controls follow the hub `permissions` list; the hub still checks every request.
- Model choice is explicit: no default or fallback; show requested and actual model.
- Full results come through the hub under current ACLs, never direct storage links.
- On principal change close streams, clear state and drop outstanding responses before rendering.

## 17.2 Building blocks and provenance

- `kumoren-ui` is a Nuxt SPA (Vue 3, Pinia, Nuxt UI, TypeScript) built by UI maintainers; Phoenix LiveView and Lustre are not used ([ADR-0036](../adr/0036-web-ui-vue-nuxt-pinia.md)).
- Rows: [§3.2](03-components.md#32-full-provenance-table), UI U01–U24.
- Not in v1: SSR, charts, syntax highlighting, analytics or error SaaS.

## 17.3 Application shape and screens

- `nuxi generate` static bundle, no Node.js in production; `index.html` for every path except `/api`, `/auth`, `/healthz`, assets.
- Screens 01–24 follow [mockups/](mockups/); behaviour lives in the embedding chapters. Routes and SSE topics:

| # | Route | Topics |
|---|---|---|
| 01 | `/signin` (static), `/welcome` | none before sign-in; `user:{id}` after |
| 02, 05, 12, 13, 17, 23 | `/`, modal or `/approvals/:approvalId`, `/schedules/:scheduleId`, `/memory`, `/connections`, `/schedules` | `user:{id}` |
| 03 | `/agents/:agentId/chat/:conversationId?` | `agent:{id}`, `turn:{id}` while a turn runs |
| 04 | `/agents/:agentId/model` | `agent:{id}` |
| 06 | `/agents` | `user:{id}`, `team:{id}` |
| 07, 18 | `/teams/:teamId/settings`, `/quotas` | `team:{id}` |
| 08 | `/chains/:chainId` | `chain:{id}` |
| 09 | `/teams/:teamId/tasks` | `team:{id}:tasks` |
| 10 | `/tasks/:taskId` | `task:{id}` |
| 11 | `/jobs/:jobId` | `job:{id}` |
| 14 | `/teams/:teamId/steward` | `team:{id}:steward` |
| 15 | `/knowledge/:pageId` | `page:{id}` |
| 16 | `/registry/skills` | `registry` |
| 19 | `/audit` | none (query screen, server-side paging) |
| 20, 21 | `/admin/install`, `/admin/runtime` | `admin` |
| 22 | `/planner`, `/planner/:agentId/:cardId?` | `user:{id}`, selected `agent:{id}` |
| 24 | `/workspace`, `/workspace/:projectId/:sessionId?` | `user:{id}`, authorized `turn:{id}`, `job:{id}` of visible sessions |
- Denied routes show code and `trace_id`; routes and topics grant nothing.
- Schedules opens 23 (readable only); `target.kind` `card` creates a Planner card, `job` a job.
- Planner 22: team or project roles do not unlock private cards.
- Workspace 24: each source and control is checked separately; observers cannot steer, stop or approve; recheck access on deep links and Back, clear state on denial.

## 17.4 API contract

- Single source `kumoren-hub/contracts/openapi.yaml`; release digest is SHA-256 of RFC 8785 JSON and must match `GET /api/v1/openapi.json`.
- UI types (`types/api.d.ts`) are generated (`openapi-typescript`) from the pinned verified asset; CI fails on drift. SSE payloads are `UiEvent*` schemas under `components.schemas` of the same document (discriminated on `type`).
- Mutations carry `x-csrf-token`, `Idempotency-Key` per intent, `Kumoren-UI-Version`; cookies only.
- Responses carry `Kumoren-Hub-Version`, `Kumoren-Min-UI-Version`; `GET /api/v1/session` and the SSE opening event return `hub_version`, `min_ui_version`.
- Act on `error.retry` ([§4.9](04-planes-and-contracts.md#49-error-catalogue)).
- v1 is additive ([§4.10](04-planes-and-contracts.md#410-versioning-and-compatibility)); `oasdiff breaking` fails hub CI.
- Below `min_ui_version`: blocking reload dialog. Support R and R−1.
- Unknown fields and event types are ignored; an unknown enum value renders as a neutral "unknown (value)" badge, never authorizing action.
- Hide new actions when `/api/v1/meta` lacks the feature, including after reconnect.

## 17.5 Event stream

### 17.5.1 Choice: multiplexed SSE

- One same-origin `GET /api/v1/events` per tab; envelopes `{topic, seq, type, ts, data}` ([§4.7](04-planes-and-contracts.md#47-event-schema)).
- `Kumoren-Topics` (topic → `after_seq`): > 32 topics or > 8 KiB → 400.
- ≤ 8 streams per session; a ninth gets 429 `rate_limited`, never evicting a tab.
- Changing the topic set replaces the stream with current per-topic cursors; late frames from the old connection are ignored (a single `Last-Event-ID` cannot cover the map).
- Writes go only over HTTP. Authorize each subscription before replay; revocation closes topics with `forbidden`.
- Resume from snapshot `as_of_seq` in commit order ([§4.11.3](04-planes-and-contracts.md#4113-notifications-are-hints)): projection and per-topic `as_of_seq` from one snapshot, then subscribe with `after_seq = as_of_seq`; on gap, `lagged` or `resync_required` resnapshot.
- Limits: tokens 50 ms/4 KiB, Markdown re-render ≤ every 150 ms and at `final`; log frames 200 lines/100 ms with line numbers; queue > 2 MiB or 1,000 frames → `lagged`, sent as `{"type": "lagged", "data": {"next_seq": n}}` if writable, else close; live log 5,000 lines, earlier via `GET /api/v1/jobs/{id}/logs?after=<line>`; reconnect 5 attempts; Presence diffs ≤ 1 per second per topic; tab hidden 5 min leaves off-route `turn:`/`job:` topics.
- Targets: 500 lines/s, < 100 ms delay, heap < 150 MB; 500 rows < 200 ms; tables > 100 rows virtualised (`virtualize`), > 500 rows (audit, usage) hub-paged; 2,000-line diff < 1 s; Stop (`POST /api/v1/turns/{id}:cancel`) clickable throughout.

| Topic | Carries | Resync source |
|---|---|---|
| `user:{user_id}` | notifications, own approval cards, `session.changed`, personal agent state | `GET /api/v1/me/inbox`, `GET /api/v1/approvals?state=pending` |
| `agent:{agent_id}` | `sleeping`/`waking`/`awake`/`error`, turn start/finish, unsaved files | `GET /api/v1/agents/{id}` |
| `turn:{turn_id}` | `token`, `tool_call.*`, `checkpoint`, `approval.request`, `job.submitted`, `call.started`, `artifact`, `usage`, `notice`, `final`, `error` | `GET /api/v1/turns/{id}` |
| `job:{job_id}` | state, queue position, log lines | `GET /api/v1/jobs/{id}`, `GET /api/v1/jobs/{id}/logs?after=&limit=` |
| `team:{team_id}`, `team:{id}:tasks`, `team:{id}:steward` | membership, agents, tasks, proposals, presence | screen list endpoints |
| `task:{task_id}`, `chain:{chain_id}`, `page:{page_id}` | object changes, viewer presence | object endpoints |
| `registry`, `admin` | labels, install checks, rollout (admin only) | list endpoints |

### 17.5.4 Reconnect without re-sending an approval

- Reconnect never resends an answer; it rereads the card. Unknown outcome: read `GET /api/v1/approvals/{id}`; re-click reuses the in-memory key.
- Turn snapshot carries committed `partial_text` per message with `as_of_seq`: replace, never append; never promote an interrupted prefix.
- `approval_already_answered`: show the decision only if authorized.
- Show nothing as answered before hub confirmation.
- Consumed `once`: a retry needs a new card; unsafe unknowns get no retry ([§4.14](04-planes-and-contracts.md#414-reconciliation-on-unknown-outcome)).

## 17.6 Sessions and authentication

- Hub is the OIDC client (code + PKCE); `__Host-kumoren_session` is `HttpOnly`, `Secure`, `SameSite=Lax`, `Path=/`, no `Domain`.
- `/auth/login?return_to=<path>` redirects only to same-origin paths.
- `csrf_token` stays in memory; nothing token-like in `localStorage`, `sessionStorage`, IndexedDB or a readable cookie.
- Expiry `401 session_expired` closes streams; popup re-auth binds generation and principal; `window.opener`, `postMessage`, popup closure or focus are not proof; never auto-submit.
- Step-up checks IdP `auth_time`, else `reauth_required`; repeat with `prompt=login`. `GET` never mutates.
- `POST /auth/logout` (CSRF) ends the hub and, if supported, IdP session; the UI clears all stores.

## 17.7 Error, loading and offline states

- Each screen: loading, empty, error/denied, recovery.
- `retry: after` waits `retry_after_ms`; `retry: same_key` retries once (never approvals); `retry: reconcile` only polls status.
- `forbidden`/`principal_revoked`: drop cache. SSE banner after 3 s; hub down: read-only.

## 17.8 State boundary

- Pinia caches only; no IdP tokens.
- No optimistic updates for approvals, grants, quotas, spend, model, roles, publish, labels, deletion, export, job cancel or Stop.
- Invalidation is event-driven; off-screen entries drop after 5 minutes.
- Amounts are shown as returned.

## 17.9 Accessibility

- WCAG 2.2 AA; keyboard access; approval focus starts on the summary; own components follow WAI-ARIA authoring practices; log view has its own find (`Ctrl+F`) with match count.
- Contrast 4.5:1; axe-core A/AA violation fails CI; manual screen-reader pass per minor; `prefers-reduced-motion` disables animation and auto-scroll easing.

## 17.10 Internationalisation

- `@nuxtjs/i18n`; English in v1; default locale `ui.defaultLocale`, per-person override in the hub profile; CI fails on a missing key; errors render from `error.code`.

## 17.11 Testing

- `vue-tsc`, Vitest, XSS corpus and Playwright smoke per PR; full and volume nightly; R/R−1 per candidate.
- Scenarios (chapter 16): 1 Stop mid-stream; 2 SSE cut with one audited answer; 3 two channels; 4 logs; 5 tables and diff; 6 re-auth without cross-account leaks; 7 reload; 8 Workspace (WS-01–03, WS-08); 9 unhashed inline script → `securitypolicyviolation` (`enforce`), no execution or report; rollback R→R−1 both modes, swapped manifest fails readiness; 10 failover order, ninth stream; 11 both `apr_9c1e` v2 renders match one payload (SQL, scope, digest, deadline, `opk_42`); 12 board ([§7.6](07-team-agents-and-tasks.md#76-task-workspace-board)).

## 17.12 Security of rendered content

- Markdown: markdown-it `html: false`, `linkify: true`, DOMPurify, only via `SafeMarkdown`; no `v-html` elsewhere.
- Links: only `https:`, `http:`, `mailto:`; `rel="noopener noreferrer nofollow"`, `target="_blank"`; show the target host when it differs from the text.
- Logs and tool output are plain text (`textContent`); images are not loaded; artifacts use `Content-Disposition: attachment`; HTML and SVG never render inline.
- CSP (enforced): `default-src 'none'; script-src 'self' <build hashes>; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self'; connect-src 'self'; worker-src 'self' blob:; frame-ancestors 'none'; base-uri 'none'; form-action 'self'; object-src 'none'`. No `unsafe-eval`; no third-party origins; no CSP report collection in v1 (no `report-uri`, `report-to`).
- Both servers verify the image's `csp-hashes.json` against the inline bytes before readiness and serve policy and index atomically; mismatch fails closed. Never union release hashes or relax the policy on rollback; keep referenced immutable assets reachable through the compatibility window; revalidate the index on navigation.
- Trusted Types: `Content-Security-Policy-Report-Only: require-trusted-types-for 'script'`, one policy for `SafeMarkdown`.
- Headers: `X-Content-Type-Options: nosniff`, `Referrer-Policy: same-origin`, `Cross-Origin-Opener-Policy: same-origin`, `Permissions-Policy` denying camera, microphone, geolocation.

## 17.13 Build and delivery

- Pinned `kumoren-ui` image; init container or static container; same origin required. Installs use `--frozen-lockfile`; `index.html` is `Cache-Control: no-store`, hashed assets `immutable, max-age=31536000`.
- Initial JS ≤ 350 KB gzip; no runtime network; rollback within R/R−1.

## 17.15 Acceptance

1. §3.2 holds every UI row; no LiveView.
2. Pinned digest, no hand-written types; `oasdiff` gate.
3. Compatibility smoke R × R−1 both ways.
4. No IdP token, turn token or session id outside the cookie.
5. Missing CSRF → 403.
6. Scenarios 1–12 pass.
7. Volume targets pass.
8. No axe A/AA violation; no executable markup.
9. No optimistic update on §17.8 controls; only same-origin requests.
