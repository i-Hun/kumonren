# 17. Web UI (`kumoren-ui`)

See [§19.1](19-workspace.md#191-product-boundaries-and-provenance) for the four product surfaces.

Purpose: this chapter specifies `kumoren-ui`, the browser application of Kumoren. It is a
single-page application written in TypeScript on Vue 3, Nuxt and Pinia with the Nuxt UI component
library, built as static assets and served from the same origin as the hub. The hub stays the only
source of truth: the UI reads and changes state only through the public JSON API `/api/v1` and
receives live updates over one multiplexed Server-Sent Events (SSE) stream per tab. The stack is an owner decision of
20 December 2026 recorded in [ADR-0036](../adr/0036-web-ui-vue-nuxt-pinia.md); it replaces the
LiveView UI part of [ADR-0018](../adr/0018-hub-and-ui-elixir-liveview.md).

On principal change close streams, clear prior state and invalidate outstanding responses before
rendering. Isolate opener contexts with COOP and bind replies to principal and session generation.
Race two approval answers: the Hub CAS selects one winner; discard late responses after logout
and refresh the authoritative state only under current rights.

## 17.1 Role of `kumoren-ui`

`kumoren-ui` is the web client of the hub and nothing else. It renders the screens of
[chapter 2](02-roles-and-journeys.md), shows streams from agents and jobs, and lets a person answer
approval cards, manage agents, memory, skills, connections, quotas and the install. It holds no
authority:

| Concern | Owner | What `kumoren-ui` does |
|---|---|---|
| Identity, session, roles, grants | hub (`Authorizer`, OIDC relying party) | reads `GET /api/v1/session`; never sees an IdP token |
| Durable state (agents, turns, approvals, jobs, tasks, memory proposals, registry, usage, audit) | hub, PostgreSQL | caches read results for display; invalidates them on events |
| Authorization of every action | hub | hides or disables controls using the permission list returned by the hub; the hub still checks every request |
| Approval decisions | hub, approval card row ([chapter 5](05-identity-and-security.md)) | sends one answer per click; never retries an answer on its own |
| Quota reservation and spend | hub and model gateway ([chapter 10](10-models-and-compute.md)) | shows reserved and settled amounts exactly as returned |
| Model choice | user request, checked by the hub | require explicit selection, no default or automatic fallback; show requested and actual model and when a switch takes effect (next turn) |
| Working context | model, within platform limits | show bounded previews; request full results separately through the hub with current ACL checks, never direct storage links; context changes do not erase audit or checkpoints |
| Rendering untrusted content (model output, tool previews, logs, knowledge pages) | `kumoren-ui` | sanitises and renders with the rules of 17.12 |
| Accessibility, localisation, layout | `kumoren-ui` | 17.9, 17.10 |

The same operations are available to the Mattermost adapter, to external clients with a personal
access token and to tests through the same `/api/v1`. No screen uses a private endpoint: if the UI
needs something, it is added to the public API with an OpenAPI description first. This is the
API-first rule of ADR-0036.

`kumoren-ui` is a separate codebase with its own lockfile, build, tests and release notes. Its
tags are independent; compatibility follows the tested release matrix, not numeric equality. It is licensed
Apache-2.0 like the rest of Kumoren ([ADR-0021](../adr/0021-fully-open-source.md)).

## 17.2 Building blocks and provenance

Provenance per [ADR-0035](../adr/0035-provenance-modes.md); the rows are also in the full table of
[chapter 3](03-components.md#32-full-provenance-table). Version notes are from
20 December 2026 and packages are pinned by the lockfile; each upgrade is a normal dependency change with
the tests of 17.11.

| Component | Version at writing | Licence | Provenance | Used for |
|---|---|---|---|---|
| TypeScript | 7.1 | Apache-2.0 | TypeScript — adopt — https://github.com/microsoft/TypeScript | all UI code, strict mode |
| Vue 3 | 3.5 | MIT | Vue — adopt — https://github.com/vuejs/core | component model, reactivity; runtime-only build, templates compiled at build time |
| Nuxt | 4.7 | MIT | Nuxt — adopt — https://github.com/nuxt/nuxt | routing, build, module system; SPA mode `ssr: false` |
| Pinia | 4.1 (`@pinia/nuxt` 1.0) | MIT | Pinia — adopt — https://github.com/vuejs/pinia | view and cache state (17.8) |
| Nuxt UI | 4.13 | MIT | Nuxt UI — adopt — https://github.com/nuxt/ui | layout, navigation, forms, tables, modals, chat components, colour mode |
| Reka UI (pulled in by Nuxt UI) | 2.12 | MIT | Reka UI — adopt — https://github.com/unovue/reka-ui | accessible primitives under Nuxt UI (focus trap, roving focus, ARIA) |
| TanStack Virtual | 3.14 (`@tanstack/vue-virtual`) | MIT | TanStack Virtual — adopt — https://github.com/TanStack/virtual | log view virtualisation; also used by the `virtualize` option of the Nuxt UI table |
| Server-Sent Events | — | Web standard | SSE — adopt — https://html.spec.whatwg.org/multipage/server-sent-events.html | browser Fetch stream, per-topic resume and bounded reconnect |
| openapi-typescript and openapi-fetch | 7.13 and 0.17 | MIT | openapi-typescript — adopt — https://github.com/openapi-ts/openapi-typescript | TypeScript types and a typed fetch client generated from the hub OpenAPI document |
| CodeMirror 6 merge view | 6.13 (`@codemirror/merge`) | MIT | CodeMirror — adopt — https://code.haverbeke.berlin/codemirror/merge | read-only diff views (steward queue, skill versions, knowledge pages, task artifacts) and the text editor of knowledge drafts |
| markdown-it | 15.1 | MIT | markdown-it — adopt — https://github.com/markdown-it/markdown-it | Markdown to HTML with raw HTML disabled |
| DOMPurify | 3.5 | MPL-2.0 or Apache-2.0 (we use Apache-2.0) | DOMPurify — adopt — https://github.com/cure53/DOMPurify | sanitising every HTML string before it reaches the DOM |
| `@nuxtjs/i18n` (vue-i18n) | 10.8 (vue-i18n 11.5) | MIT | Nuxt i18n — adopt — https://github.com/nuxt-modules/i18n | message catalogues, locale switch |
| Vitest | 5.1 | MIT | Vitest — adopt — https://github.com/vitest-dev/vitest | unit and component tests |
| Nuxt test utils | 4.5 | MIT | Nuxt test utils — adopt — https://github.com/nuxt/test-utils | mounting components inside a Nuxt environment |
| Playwright | 1.66 | Apache-2.0 | Playwright — adopt — https://github.com/microsoft/playwright | end-to-end tests against a running hub |
| axe-core with Playwright | 4.14 (`@axe-core/playwright`) | MPL-2.0 | axe-core — adopt — https://github.com/dequelabs/axe-core | automated accessibility checks in end-to-end tests (test-time only, not shipped) |
| oasdiff | 1.46 | Apache-2.0 | oasdiff — adopt — https://github.com/oasdiff/oasdiff | breaking-change check of the OpenAPI document in CI (17.4) |
| WCAG 2.2 | — | W3C document licence | WCAG 2.2 — adopt — https://www.w3.org/TR/WCAG22/ | accessibility target, level AA |
| Chat layout patterns (streaming, tool blocks, stop) | — | MIT | LibreChat — idea — https://github.com/LibreChat-AI/LibreChat | interaction ideas only, no code |
| Screens, stores, event client, Markdown pipeline configuration, log view, approval card component | — | Apache-2.0 (ours) | own, no reference | everything specific to Kumoren |

Licence notes. MPL-2.0 is file-level copyleft: axe-core is used unmodified, so
nothing changes for Kumoren; a patch to its files would have to be published under MPL-2.0.
DOMPurify is dual-licensed; the release manifest records the Apache-2.0 choice. No library on the
list has a commercial-only tier that Kumoren depends on; the Nuxt UI components used are the free
MIT package, not a separate paid template.

Not used in v1, by decision: no server-side rendering, no charting library (quota and usage screens
use tables and progress bars; a chart library is a new provenance row if needed), no syntax
highlighter (code blocks render as plain monospaced text), no global state other than Pinia, no
CSS framework other than what Nuxt UI brings, no analytics or error-reporting SaaS.

## 17.3 Application shape and screens

[22 Planner](mockups/22-planner.html) ([PNG](mockups/22-planner.png)),
[23 Schedules](mockups/23-schedules.html) ([PNG](mockups/23-schedules.png)) and
[24 Workspace](mockups/24-workspace.html) ([PNG](mockups/24-workspace.png)) illustrate
the [Atlas walkthrough](19-workspace.md). Screen 12 is a scoped view of the same
schedule records as 23. Screen 09 is shared; never populate it from 22 without
explicit authorized publication.

Nuxt runs with `ssr: false`. `nuxi generate` produces `index.html`, hashed JavaScript and CSS chunks
and static assets. There is no Node.js process in production. Routes are client-side; the hub (or
the static file container, 17.13) returns `index.html` for every path under `/` that is not
`/api`, `/auth`, `/healthz` or an asset.

The mockups in [`mockups/`](mockups/) are generic HTML and PNG. They show layout, content and
states, not the implementation: every screen is built from Nuxt UI components and our own
components on top of them. The mockup CSS (`kumoren.css`) is not shipped.

| Mockup | Route | Main Nuxt UI components | SSE topics |
|---|---|---|---|
| 01 sign-in | `/signin` (static), `/welcome` | `UPageCard`, `UButton`, `UAlert` | none before sign-in; `user:{id}` after |
| 02 home | `/` | `UDashboardGroup`, `UDashboardSidebar`, `UDashboardPanel`, `UCard`, `UBadge` | `user:{id}` |
| 03 chat | `/agents/:agentId/chat/:conversationId?` | `UChatMessages`, `UChatMessage`, `UChatPrompt`, `UBanner` | `agent:{id}`, `turn:{id}` while a turn runs |
| 04 model choice | `/agents/:agentId/model` | `USelectMenu`, `URadioGroup`, `UAlert` | `agent:{id}` |
| 05 approval | modal on any route, `/approvals/:approvalId` | `UModal`, own approval card component, `UButton` | `user:{id}` |
| 06 agents | `/agents` | `UTable` (virtualised over 100 rows), `UBadge` | `user:{id}`, `team:{id}` |
| 07 team settings | `/teams/:teamId/settings` | `UForm`, `UFormField`, `UTabs` | `team:{id}` |
| 08 delegation | `/chains/:chainId` | own chain component, `UTable` | `chain:{id}` |
| 09 board | `/teams/:teamId/tasks` | own board columns, `UCard`, `UAvatarGroup` | `team:{id}:tasks` |
| 10 task | `/tasks/:taskId` | `UTabs`, `UTimeline`, merge view | `task:{id}` |
| 11 job | `/jobs/:jobId` | own log view, `UProgress`, `UButton` | `job:{id}` |
| 12 schedule and offline grant detail | `/schedules/:scheduleId` | `UCard`, `UTable`, `UAlert` | `user:{id}` |
| 13 memory | `/memory` | `UTable`, `UModal` | `user:{id}` |
| 14 steward queue | `/teams/:teamId/steward` | `UTable`, merge view | `team:{id}:steward` |
| 15 knowledge | `/knowledge/:pageId` | Markdown pipeline (17.12), merge view, CodeMirror editor | `page:{id}` |
| 16 skills | `/registry/skills` | `UTable`, `UTabs`, merge view | `registry` |
| 17 connections | `/connections` | `UTable`, `UModal` | `user:{id}` |
| 18 quotas | `/quotas` | `UTable`, `UProgress` | `team:{id}` |
| 19 audit | `/audit` | `UTable` (server-side paging), `UInput` | none (query screen) |
| 20 admin install | `/admin/install` | `UTable`, `UAlert`, `UStepper` | `admin` |
| 21 runtime rollout | `/admin/runtime` | `UTable`, `UProgress` | `admin` |
| 22 Agent Planner | `/planner`, `/planner/:agentId/:cardId?` | own board columns, `UCard`, `UBadge` | `user:{id}`, selected `agent:{id}` |
| 23 all accessible schedules | `/schedules` | `UTable`, `USelectMenu`, `UBadge` | `user:{id}` |
| 24 Kumoren Workspace | `/workspace`, `/workspace/:projectId/:sessionId?` | `UTabs`, `UTable`, own log and diff views | `user:{id}`, authorized `turn:{id}` and `job:{id}` for visible sessions |

Component names follow Nuxt UI 4. Where a component does not exist in the pinned version (for
example a description list), it is our own component composed from Nuxt UI primitives and listed
as own in 17.2. Screen behaviour, roles, API calls per screen and states are specified in the
chapters that embed the mockups; this chapter does not repeat them.

Navigation shows only entries the person may use, from the `permissions` array of
`GET /api/v1/session`. A route the person cannot use shows the standard denied state with the
error code and `trace_id` from the hub, never a blank page. Neither the route nor the topic grants access.

- **Schedules** always opens 23. Filter and count only readable schedules. Selecting a row
  opens [12](mockups/12-schedules.html) for that ID; Back restores the list filters and position
  after revalidation. Check grant inspection and management separately. Show `target.kind`:
  `job` dispatches a job; `card` creates a Planner card, not a job or session. Follow the actual
  occurrence's card ID only with card read access; otherwise omit even the title and link.
- **Agent Planner** opens 22 for an authorized agent. A team role or project membership does
  not unlock another person's private cards. Check start separately from read. The link to
  **Workspace** selects a permitted project on 24; it does not claim the card or launch a turn.
- **Workspace** lists only readable projects and sessions. Check each source, download and
  control independently. A read-only observer cannot steer, stop or approve. Recheck access
  on deep links, Back and history restoration before showing any cached value. On denial or
  revocation clear protected state, including previews, selection and subscriptions (17.5.2).
  Read lists and detail via authorized HTTP snapshots on entry, explicit refresh and invalidation;
  the topics above carry only the events in 17.5.3, never a private feed on the Team board.

## 17.4 API contract

### 17.4.1 Single source

The sole OpenAPI 3.1 source is `kumoren-hub/contracts/openapi.yaml`. Hub CI validates it,
rejects duplicate keys and unresolved references, and emits a bundled JSON release asset.
Record SHA-256 of canonical JSON (RFC 8785 after the same pinned bundling step) in the release
manifest. CI compares normalized content and digest across YAML, asset and the running
`GET /api/v1/openapi.json`; route and request/response tests check the Wisp/Mist hub against that contract.
Neither controller annotations nor generated JSON are a second editable specification.

`kumoren-ui` never writes API types by hand:

1. Pin the hub release asset and its digest from the compatibility matrix. Verify before
   generation; an absent or mismatched digest fails CI.
2. `openapi-typescript` generates `types/api.d.ts`; `openapi-fetch` provides the typed client.
   Generation runs in `postinstall` and in CI; CI fails if the generated file differs from the
   committed one.
3. SSE event payloads are described in the same document under `components.schemas`
   (`UiEvent*` schemas, a discriminated union on `type`), so the event client is typed from the
   same source.
4. One wrapper (`useApi`) adds the CSRF header, the `Idempotency-Key` for mutations, the
   `Kumoren-UI-Version` header and the mapping of the error envelope of
   [chapter 4](04-planes-and-contracts.md#49-error-catalogue) to typed errors.

### 17.4.2 Conventions used by the UI

The conventions of [chapter 4](04-planes-and-contracts.md#44-conventions-shared-by-every-hub-contract)
apply unchanged: prefixed UUIDv7 ids, RFC 3339 times, cursor pagination with `limit ≤ 500`, one
error envelope, `traceparent` propagation. Additions for the browser:

| Item | Rule |
|---|---|
| Authentication | session cookie only (17.6); `Authorization` headers are never set by the UI |
| CSRF | `x-csrf-token` header on every `POST`, `PUT`, `PATCH`, `DELETE` |
| Idempotency | `Idempotency-Key` generated once per new user intent, kept in memory with the pending request; reused only for that intent under §17.7; approval answers require an explicit click |
| Versions | request header `Kumoren-UI-Version`; response headers `Kumoren-Hub-Version`, `Kumoren-Min-UI-Version` |
| Errors | the UI acts on `error.retry` (`never`, `same_key`, `after`, `refresh`, `reconcile`) and shows `error.code` and `trace_id` in every error state |
| Large payloads | artifacts and logs older than the live window are downloaded through authenticated hub handles (chapter 8), never proxied through the UI bundle |

### 17.4.3 Versioning and N/N−1 compatibility

| Rule | Detail |
|---|---|
| API major | `/api/v1`; v2 requires an ADR and at least two distribution releases of concurrent support |
| Change inside v1 | additive only: new endpoints, new optional request fields, new response fields, new enum values that clients must tolerate; deprecations carry `Deprecation` and `Sunset` headers as specified in §18.7; no removal within v1 ([chapter 4](04-planes-and-contracts.md#410-versioning-and-compatibility)) |
| Breaking-change gate | CI of the hub runs `oasdiff breaking` against the document of the previous minor release; any breaking change inside v1 fails the build |
| Support window | R denotes a distribution release, not matching component versions. Test both UI and hub against their mapped R and R−1 peers |
| UI tolerance | the UI ignores unknown fields and unknown event types; an unknown enum value renders as a neutral "unknown (value)" badge, never as authorization to act |
| Version handshake | `GET /api/v1/session` and the SSE opening event return `hub_version` and `min_ui_version`. If the running UI is older than `min_ui_version`, the UI shows a blocking "Kumoren was updated — reload" dialog; unsent input is kept in memory until the reload. If the hub is newer but within the window, a non-blocking banner offers a reload |
| Compatibility test | the UI CI runs the end-to-end smoke suite (17.11) against hub R and R−1 images; the hub CI runs the same suite with UI R−1; test rollback in both directions and hide new actions when `/api/v1/meta` lacks the feature, including after reconnect |

During a rolling upgrade a browser tab may run UI R−1 against hub R for hours; the window above is
what makes that safe. Independent UI rollback can also create this mismatch in either delivery mode.

## 17.5 Event stream

### 17.5.1 Choice: multiplexed SSE

One same-origin `GET /api/v1/events` per tab carries `text/event-stream` from
Wisp/Mist. The UI uses streaming Fetch to send headers and inspect status codes.
Each SSE `data` payload carries one JSON envelope projecting [chapter 4 events](04-planes-and-contracts.md#47-event-schema)
or a control message. A bounded subscription header (`Kumoren-Topics`, a JSON map of
ASCII topic names to integer `after_seq` cursors) avoids credentials or content in URLs.
Before streaming reject malformed or duplicate entries, more than 32 topics or a header
above 8 KiB (400). Admit at most 8 live streams per web session across the serving pods;
atomically acquire a slot before opening and release on close. Reclaim dead connections
under [§4.11.2](04-planes-and-contracts.md#4112-leadership); never evict another tab to admit a ninth.
Return `rate_limited` (429) before allocating a stream queue when full.
Changing the topic set replaces the stream with current per-topic cursors; ignore
late frames from the old connection. A single `Last-Event-ID` cannot cover this map.

Disable caching and proxy buffering; flush heartbeats as SSE comments before the
idle timeout. Presence follows authorized subscriptions, not user-supplied identity.
Retry transient disconnects with jittered exponential backoff (five attempts), then
show a manual reconnect control. When streaming is blocked, use HTTP snapshots and
explicit refresh; never infer action success from reconnect or replay a mutation.

### 17.5.2 Rules of use

- **SSE carries updates; HTTP requests carry writes.** Every mutation (send a message, stop a turn,
  answer an approval, cancel a job, publish, reject) is an HTTP request to `/api/v1` with CSRF and
  `Idempotency-Key`. The stream never accepts a mutating message. This keeps one authorization,
  idempotency and audit path and makes every action available to non-browser clients.
- **Authenticate every stream** with the session cookie and `x-csrf-token` header.
  Enforce same-origin requests. Run `Authorizer` per subscription, before replay
  and before live delivery (including source ACLs); unknown means deny.
- **Revocation reaches the stream.** When a session ends, roles change, or the person is revoked
  (5.5, 5.6 of [chapter 5](05-identity-and-security.md)), the hub broadcasts `session.changed` to
  `user:{id}`; the server closes topics the person may no longer read with `forbidden`, and on
  session end closes the stream. The UI then refetches the session (17.6).
  Discard queued forbidden data server-side and clear affected stores even if the
  stream drops before notification: invalidate protected views on disconnect and
  revalidate session and resource permissions before displaying them again.

### 17.5.3 Topics, envelope and resume

| Topic | Carries | Durable source for resync |
|---|---|---|
| `user:{user_id}` | notifications, approval cards addressed to the person (created, answered, expired), session and role changes, agent state of personal agents | `GET /api/v1/me/inbox`, `GET /api/v1/approvals?state=pending` |
| `agent:{agent_id}` | agent state (`sleeping`, `waking`, `awake`, `error`), turn started or finished, unsaved files notice | `GET /api/v1/agents/{id}` |
| `turn:{turn_id}` | projection of turn events: `token`, `tool_call.*`, `checkpoint`, `approval.request`, `job.submitted`, `call.started`, `artifact`, `usage`, `notice`, `final`, `error` | `GET /api/v1/turns/{id}` (messages so far, tool blocks, status) |
| `job:{job_id}` | job state, queue position, log lines | `GET /api/v1/jobs/{id}`, `GET /api/v1/jobs/{id}/logs?after=&limit=` |
| `team:{team_id}`, `team:{id}:tasks`, `team:{id}:steward` | membership, agent list, task and proposal changes, presence | list endpoints of the screens |
| `task:{task_id}`, `chain:{chain_id}`, `page:{page_id}` | changes of one object, presence of viewers | object endpoints |
| `registry`, `admin` | registry labels, install checks, rollout progress (admin roles only) | list endpoints |

Data envelopes carry `{"topic", "seq", "type", "ts", "data"}`. Use the durable turn sequence
of [§4.7](04-planes-and-contracts.md#47-event-schema) and the commit-ordered topic cursors of
[§4.11.3](04-planes-and-contracts.md#4113-notifications-are-hints), never a SQL sequence,
actor-local counter, job line number or maximum outbox ID.

1. Read the authorized HTTP projection and its per-topic `as_of_seq` together from one
   consistent snapshot. Replace matching local data and cursor together. Reject replies for
   superseded subscriptions, sessions or older snapshots.
2. Subscribe with `after_seq = as_of_seq` for each topic. On reconnect first revalidate
   access; reuse a cursor only with its matching projection, otherwise repeat step 1.
3. Replay committed events above that prefix and join live delivery without gaps (§4.11.3).
   A coalesced frame preserves ordered envelopes, not just the last cursor. Turn takeover
   continues the same durable sequence; the actor cache is disposable.
4. On invalid cursor, retention gap, compaction, `lagged` or `resync_required`, stop applying
   that topic and repeat step 1. Never skip to a suggested next sequence or patch a gap.
5. Drop duplicates at or below the applied cursor. Advance only after processing the next
   contiguous event; if the hub cannot expose a contiguous authorized projection, invalidate
   and resync instead of exposing hidden events or waiting for their payloads.

### 17.5.4 Reconnect without re-sending an approval

An approval card is a durable row; an approval answer is an HTTP request; the stream only reports
state. The UI therefore guarantees:

- On reconnect, the UI restores topics per §17.5.3 and refetches
  `GET /api/v1/approvals?state=pending` and the state of any approval for which it has an answer in
  flight. It never resends an answer as part of reconnect.
- If an answer request ended with a network error (outcome unknown), the card shows "checking…" and
  the UI reads `GET /api/v1/approvals/{id}`. If the stored decision is this person's, the card shows
  it only while visible; if the card is still pending and actionable, the buttons are enabled again and a new click reuses the
  in-memory `Idempotency-Key` of the first click (same intent), so the hub returns the stored
  response if the first request did arrive.
- If another channel (Mattermost, another tab) answered first, the hub returns
  `approval_already_answered`; show the stored decision, identity and time only if still authorized
  ([chapter 5](05-identity-and-security.md), review B14).
- After a full page reload the in-memory key is gone; a second click produces a new key, and the
  hub's first-valid-write rule and `request_version` binding still make a duplicate decision
  impossible.
- The UI never shows an approval as answered before the hub confirmed it (17.8).
- A turn snapshot includes the committed `partial_text` by message and matching `as_of_seq`;
  replace rather than append the prefix, and use the stored messages after `final`. Never
  promote an interrupted prefix to a completed answer.
- Permission to reconcile an outcome and permission to display it are independent. A Hub probe
  does not grant the browser access to the answer or evidence. A read grant cannot authorize a
  probe or retry. If visibility expires, discard the old card and ignore late replies and events.
- Answer deduplication does not authorize another tool attempt. If `once` was consumed,
  show a **new** pending card and request version for a permitted retry, even after
  leadership loss between authorization and send. Never reuse the old answer or its
  HTTP key. A still-live `session` or managed grant needs fresh server authorization.
  After a lost response reconcile first: only bounded keyed (same operation key) or
  natural retries qualify. Show unsafe unknowns as requiring human resolution, not
  as a retry button. Revocation blocks new claims, not an already accepted attempt (§4.14); changed parameters mean a new operation.

### 17.5.5 Backpressure and volume

| Stream | Server side | Client side |
|---|---|---|
| Tokens | the hub coalesces `token` events into frames every 50 ms or 4 KiB, whichever comes first | appends text in one `requestAnimationFrame` per frame; Markdown is re-rendered at most every 150 ms and once at `final` |
| Job log | the hub batches lines into frames of up to 200 lines or 100 ms; each line carries its line number | the log view keeps a live window of the last 5,000 lines in a ring buffer; earlier lines are loaded on scroll through `GET /api/v1/jobs/{id}/logs?after=<line>` |
| Per-stream queue | if the outbound queue of a stream exceeds 2 MiB or 1,000 frames, the hub stops sending on the lagging topics and, if writable, sends `{"type": "lagged", "data": {"next_seq": n}}` | on `lagged` the UI resyncs that topic (17.5.3 step 4); for job logs it fetches the missing range by line number |
| Presence | diffs only, rate-limited to one per second per topic | applied as diffs |
| Hidden tab | — | after 5 minutes hidden, the UI leaves `turn:` and `job:` topics that are not the current route and rejoins with the cursor when visible |

If the stream cannot flush a `lagged` control event, close it rather than growing
the queue. Resume by cursor or refetch the HTTP snapshot after reconnect.

Volume targets (checked in 17.11):

- 5,000 log lines streaming at 500 lines per second render without input delay over 100 ms; the
  tab's JavaScript heap stays under 150 MB.
- A 500-row table sorts and filters in under 200 ms on a mid-range laptop. Tables over 100 rows use
  the Nuxt UI table `virtualize` option (TanStack Virtual); tables over 500 rows (audit, usage) are
  paged and filtered by the hub, never loaded whole.
- A 2,000-line diff renders in the merge view in under 1 s and scrolls without blocking input.
- A token stream of 50 tokens per second shows each frame within 100 ms of receipt; Stop
  (`POST /api/v1/turns/{id}:cancel`) is clickable throughout.

## 17.6 Sessions and authentication

`kumoren-ui` uses the backend-for-frontend pattern: the hub is the OIDC client, the browser holds only
a hub session cookie.

| Step | What happens |
|---|---|
| Sign-in | the UI navigates to `/auth/login?return_to=<path>`; the hub runs the authorization code flow with PKCE against the company IdP (or bundled Keycloak), handles `/auth/callback`, creates the session and redirects to `return_to` (same-origin paths only) |
| Cookie | `__Host-kumoren_session`: `HttpOnly`, `Secure`, `SameSite=Lax`, `Path=/`, no `Domain`; value is an opaque session id, server-side session row in PostgreSQL |
| CSRF | `GET /api/v1/session` returns a `csrf_token` bound to the session; the UI keeps it in the Pinia session store (memory only) and sends it as `x-csrf-token` on mutations and on the SSE fetch |
| Tokens | IdP access, refresh and ID tokens stay in the hub; nothing token-like is written to `localStorage`, `sessionStorage`, IndexedDB or a readable cookie |
| Lifetime | [§5.5](05-identity-and-security.md#55-sessions-and-group-changes) governs expiry and freshness; display hub deadlines, never extend access locally |
| Expiry | a request returns `401 session_expired`; the stream closes with the same reason |
| Re-authentication | on expiry freeze the view, close streams and hide unsent input in memory only. Use the one-time flow below. If the popup is blocked, offer a full redirect with a validated `return_to` and warn that input will be lost |
| Step-up | for permissions marked `step_up` (break-glass, `always`, admin restore), the hub evaluates IdP `auth_time` against its freshness policy, not popup completion time. Missing or stale proof: `reauth_required`; repeat the flow with `prompt=login`, then recheck |
| Sign-out | `POST /auth/logout` (CSRF) ends the session in the hub and, if the IdP supports it, at the IdP; the UI clears all stores |
| Revocation | role or group changes and revocation arrive as `session.changed` on `user:{id}` (17.5.2); the UI refetches the session and removes cached data the person may no longer see |

**One-time return through the hub.** The initiating tab keeps a random challenge in memory.
Bind its digest to the hub login transaction, prior session generation, principal `(iss, sub)`
and purpose before redirecting the popup to the IdP. On a validated OIDC callback the hub
rotates the session and records the resulting generation against that transaction. Do not rely
on `window.opener`, `postMessage`, popup closure or focus as proof. On explicit Continue,
confirm the challenge once through the hub under the new cookie (CSRF-protected POST, no
secrets in URLs). Require the exact generation, principal, purpose and unused transaction;
reject expired, revoked, superseded or replayed bindings. Refresh session, CSRF and resource
permissions before restoring only the same user's authorized draft. On mismatch or failure
clear all old state; a different principal starts empty. Never submit a pending action on
return; reload its status and deadline before accepting a new click.

`SameSite=Lax` (not `Strict`) is required because the IdP redirect back to `/auth/callback` is a
top-level cross-site navigation. Mutations are protected by the CSRF token and by `Lax` together;
`GET` endpoints never change state.

## 17.7 Error, loading and offline states

Every screen implements the four states of the mockups: loading, empty, error/denied and recovery.

| Condition | UI behaviour |
|---|---|
| `retry: after` (for example `rate_limited`, 429) | banner with the wait time from `retry_after_ms`; automatic retry only for reads |
| `retry: same_key` | one automatic retry of the same request with the same `Idempotency-Key` for idempotent operations other than approval answers; then a manual retry button |
| `retry: reconcile` | no retry; the screen shows "outcome unknown, checking" and polls only the authorized status projection until settled; stop and clear on loss of read access, never trigger the probe from the UI ([chapter 4](04-planes-and-contracts.md#414-reconciliation-on-unknown-outcome)) |
| `forbidden`, `principal_revoked` | denied state with code and `trace_id`; cached data of the object is dropped |
| SSE down | reconnect banner after 3 s ("Reconnecting…"); revalidate through HTTP before enabling controls that need live state; after reconnect the banner disappears and topics resync |
| Hub unreachable (API and SSE) | non-sensitive read-only stale view with a timestamp of the last successful read; all mutating controls disabled |

## 17.8 State boundary

The hub is the source of truth. Pinia holds only view state and a cache of hub reads.

| Store | Holds | Never holds |
|---|---|---|
| `session` | user id, display name, roles, permission list, `csrf_token`, hub and UI versions, locale | IdP tokens, secrets |
| `cache` | normalised read results keyed by resource id, each with `as_of_seq` and fetch time | anything not returned by the hub |
| `streams` | per-topic last applied `seq`, in-progress token text of running turns, live window of job logs | completed messages (they are read from the hub at `final`) |
| `pending` | in-flight mutations: intent id, `Idempotency-Key`, request, status | results not yet confirmed |
| `ui` | layout, sidebar state, table column choices, filters, draft text of the chat prompt | server data |

Rules:

1. **Optimistic updates are forbidden** for approval answers, grants, quotas, budgets, spend, model
   choice, membership and roles, steward publish or reject, registry labels, deletion and export of
   data, job cancel and turn stop. These controls show a pending state until the hub confirms, then
   render the hub's answer.
2. Optimistic updates are allowed only for view state (filters, layout, local sorting) and for the
   echo of a sent chat message, which is marked "sending" until the hub returns the message id and
   removed if the hub rejects it.
3. **Invalidation is event-driven.** Every SSE data event names the resources it changes; the cache
   marks them stale and refetches those visible on screen. Entries not on screen are dropped after
   5 minutes. There is no time-based polling except the reconcile case of 17.7.
4. Data from a topic the person was removed from is deleted from all stores at once.
5. Nothing from the stores is persisted across a page load, except `ui` preferences in
   `localStorage` (layout only; no content, no identifiers of other people).
6. Money and token amounts are displayed exactly as returned (decimal strings from the hub), never
   recalculated in the browser. Person, agent and team views are projections of the same
   [root reservation and sublimits](10-models-and-compute.md#107-reservation-and-settlement), not additive charges.

## 17.9 Accessibility

Target: WCAG 2.2 level AA for every screen in [chapter 2](02-roles-and-journeys.md).

- Interactive components come from Nuxt UI on Reka UI primitives, which provide keyboard handling,
  focus traps in modals and ARIA roles. Own components (approval card, log view, board, chain view)
  follow the WAI-ARIA authoring practices for their closest pattern.
- Every action is reachable by keyboard; focus is visible; the approval modal traps focus, starts
  on the summary, not on Approve, and returns focus to the trigger on close.
- Streaming text is in a region with `aria-live="polite"` that announces the completed message at
  `final` and a short "agent is answering" status at start, not every token.
- Agent and job states use text labels in addition to colour; contrast meets 4.5:1 in both colour
  modes.
- `prefers-reduced-motion` disables animated transitions and auto-scroll easing.
- The log view supports find (`Ctrl+F` inside the virtualised view through our own search, because
  browser find cannot see unrendered rows) and announces the match count.
- Automated: axe-core runs in every end-to-end test on each screen state; any violation of level A
  or AA fails CI. Manual: a keyboard-only and a screen-reader pass (NVDA or VoiceOver) on the chat,
  approval and steward screens before each minor release.

## 17.10 Internationalisation

- All user-visible strings are in message catalogues through `@nuxtjs/i18n`; English ships in v1;
  further locales are catalogue files contributed by installers. CI fails on a missing key in the
  English catalogue.
- The default locale is the hub setting `ui.defaultLocale`; a person can override it (stored in the
  hub profile, not only in the browser).
- Error messages are rendered from `error.code` through the catalogue; the hub `message` is shown
  only as a detail.
- Dates, numbers and currency use `Intl` with the person's locale; times are shown in the browser
  time zone with the zone name; audit screens also show UTC.
- Content created by people or agents is never translated by the UI.

## 17.11 Testing

| Level | Tool | Scope | Gate |
|---|---|---|---|
| Types | `vue-tsc` strict | all code, generated API types | build fails on error |
| Unit | Vitest | stores, event client (resume, `lagged`, `resync_required`), Markdown pipeline, error mapping | every pull request |
| Component | Vitest with Nuxt test utils | approval card states, log view, chat message rendering, tables | every pull request |
| Sanitisation corpus | Vitest | a corpus of XSS payloads in Markdown, tool previews, file names and log lines must produce no executable markup | every pull request |
| End-to-end | Playwright against the hub in `local` mode with a fake model endpoint and a fake IdP | the journeys of [chapter 2](02-roles-and-journeys.md) | every pull request (smoke), nightly (full) |
| Compatibility | Playwright smoke | UI R against hub R and R−1; UI R−1 against hub R | every release candidate |
| Accessibility | axe-core in Playwright, manual pass | 17.9 | every pull request (automated), every minor (manual) |
| Volume | Playwright with tracing and heap snapshots | 17.5.5 targets | nightly and release |

Required end-to-end scenarios (also part of [chapter 16](16-acceptance-and-release.md)):

1. Token stream: a turn streams 2,000 tokens; Stop mid-stream ends the turn; the final message
   equals the hub's stored message.
2. Reconnect: the SSE stream is cut by a test proxy during a stream and during a pending
   approval; after reconnect the stream continues from the last `seq` without duplicates or gaps,
   and the hub audit shows exactly one answer when the first click races the cut. A second
   click is possible only if the hub still reports the card pending; reuse the same intent key.
   Separately inject leader loss after `once` consumption before send and after a keyed
   send with lost response. Verify zero automatic retries, one fresh card per allowed
   retry and at most one effect across attempts. Unsafe unknowns never get a retry card.
3. Two channels: the same card is answered in Mattermost (fake adapter) and in the browser; the
   browser shows "already answered" with the other decision only if still readable; otherwise it clears the card.
4. Logs: 5,000 lines stream; scrolling back loads earlier lines by number; the heap stays under the
   budget.
5. Tables and diff: a 500-row agents table filters and sorts within budget; a 2,000-line diff opens
   and scrolls within budget.
6. Session: idle expiry triggers popup re-authentication without losing a typed draft; revocation
   closes topics and clears cached data. Cross an external IdP with COOP on, repeat for step-up;
   replay the callback and switch principal in another tab: no draft, decision or old response crosses accounts.
7. Version window: a UI older than `min_ui_version` shows the reload dialog.
8. As operator follow Home → Schedules → Daily comparison → Compare runs → Atlas and return
   via the same IDs (23 → 12 → 22 → 24 and back). Assert no launch. As a read-only observer
   attempt Stop directly: denied, no change. As an unrelated member try private deep links;
   revoke access mid-stream and navigate Back. No cached card, labels, counts or late output.
   Repeat with reconciliation allowed but display denied, then the converse. Check Hub records
   per [WS-01–03 and WS-08](19-workspace.md); the [observer fixture](mockups/states/observer.html)
   illustrates denial only and does not exercise the Authorizer.
9. Under the served policy attempt an unhashed inline script. Observe `securitypolicyviolation`
   with disposition `enforce`, no execution and no report request or audit entry. Roll UI R back
   to R−1 on hub R in both modes: correct bootstrap runs; a swapped manifest fails readiness.
10. Fail over after token 1,000: prefix appears once. Hold outbox ID 100 open while 105
    commits; reconnect between commits. Both changes appear once in commit order, including
    the later commit with smaller ID. Reject a ninth stream and a 33rd topic without disturbing
    admitted tabs; release one slot and reconnect.
11. Compare both permitted renders of `apr_9c1e` v2 against one hub payload (exact SQL,
    scope, digest, deadline and `opk_42`); changing the predicate invalidates both. Expire
    the card during a managed request: no write. `web_only` exposes no messenger decision.
12. On [09/10](mockups/09-board.html) compare distinct assignee counts with filtered export.
    Block on two predecessors, finish one: no Start. Try agent acceptance, revoke B before
    return and restore Atlas offline: no acceptance, private data or launch. Repeat with a
    human assignee and manual submission ([§7.6](07-team-agents-and-tasks.md#76-task-workspace-board)).

## 17.12 Security of rendered content

All content from models, tools, logs, files, knowledge pages and other people is untrusted.

| Content | Rendering |
|---|---|
| Agent and human chat messages, knowledge pages | Markdown through markdown-it with `html: false`, `linkify: true`; then DOMPurify with an allow-list (headings, paragraphs, lists, emphasis, code, pre, blockquote, tables, links); then inserted through one component (`SafeMarkdown`) — the only place where `v-html` is allowed (lint rule) |
| Links | only `https:`, `http:` and `mailto:`; `rel="noopener noreferrer nofollow"`, `target="_blank"`; the displayed host is shown next to link text that differs from the target |
| Images in Markdown | not loaded; shown as a link with the alt text (CSP also blocks remote images) |
| Tool call previews, tool results, terminal output, job logs | plain text (`textContent`) in monospaced blocks; ANSI colour codes are converted to class names by our own parser or stripped; no HTML interpretation |
| File names, ids, error messages | text interpolation only |
| Diffs | CodeMirror renders text into its own DOM; content is never interpreted as HTML |
| Artifacts | downloaded with `Content-Disposition: attachment` from an authenticated hub handle; HTML and SVG artifacts are never rendered inline |

Content Security Policy, set by whatever serves `index.html`:

```text
default-src 'none'; script-src 'self' <build hashes>; style-src 'self' 'unsafe-inline';
img-src 'self' data: blob:; font-src 'self'; connect-src 'self'; worker-src 'self' blob:;
frame-ancestors 'none'; base-uri 'none'; form-action 'self'; object-src 'none';
```

- No `'unsafe-eval'`: templates are compiled at build time and the runtime-only Vue build is used.
- Inline scripts that Nuxt emits for SPA mode (configuration, colour-mode bootstrap) are hashed at
  build time. The pinned UI image contains `csp-hashes.json`, the exact index and its hashed
  assets. Both servers verify the manifest against those inline bytes before readiness and
  serve the matching policy and index atomically. Missing or mismatched files fail closed.
  Never union release hashes or relax the policy on rollback. Keep referenced immutable
  assets reachable through the compatibility window; revalidate the index on navigation.
- `style-src 'unsafe-inline'` is accepted because Vue style bindings and Nuxt UI set inline style
  attributes; it does not allow script execution.
- No CSP report collection in v1: no `report-uri`, `report-to`, reporting endpoint or audit
  ingestion. Browser-local diagnostics only. The policy above is enforced.
- Trusted Types use a separate `Content-Security-Policy-Report-Only: require-trusted-types-for 'script'`
  header in v1 with one policy used by `SafeMarkdown`; enforcement
  is switched on after the compatibility of the pinned Vue and Nuxt UI versions is proven by the
  test suite.
- Other headers: `X-Content-Type-Options: nosniff`, `Referrer-Policy: same-origin`,
  `Cross-Origin-Opener-Policy: same-origin`,
  `Permissions-Policy` denying camera, microphone and geolocation.
- No third-party origins at runtime: fonts and icons are bundled; Nuxt UI icon sets are included
  at build time, not fetched from an icon CDN.

## 17.13 Build and delivery

| Item | Rule |
|---|---|
| Build | `nuxi generate` with `ssr: false`; Node.js LTS in CI only; output is a directory of static files |
| Reproducibility | lockfile committed; installs with `--frozen-lockfile`; the bundle digest is recorded in the release manifest with the SBOM ([chapter 3](03-components.md)) |
| Default delivery | the bundle ships in its own pinned `kumoren-ui` image; an init container of the hub pod copies it into a shared `emptyDir` at start ([chapter 18](18-repositories.md), [ADR-0037](../adr/0037-repository-boundaries.md)), and the hub serves it with `index.html` as `Cache-Control: no-store` and hashed assets as `immutable, max-age=31536000`; the UI version is pinned in `compatibility.yaml` next to the hub version |
| Optional delivery | a separate unprivileged static file container (`kumoren-ui` image) behind the same ingress host: `/` to the UI container, `/api`, `/auth`, `/healthz` to the hub. Used when an installer wants to ship UI patches without a hub release. The container must set the same CSP and headers; the Helm chart provides both modes |
| Same origin | required in both modes: cookie, CSRF and CSP assume UI and hub share one origin. A UI on another origin is not supported |
| Size budget | initial JavaScript ≤ 350 KB gzip; CodeMirror and the merge view load only on screens that need them; CI fails if the budget is exceeded |
| Offline install | the bundle needs no network at runtime; it is part of the image set mirrored for offline installs ([chapter 12](12-installation.md)) |
| Rollback | in both modes the UI image is pinned in values and rolled back independently of the hub within the R/R−1 window; init-container delivery rolls the hub pods without changing the hub image |

## 17.14 Failure modes

| Failure | Detection | Behaviour |
|---|---|---|
| Stream slots exhausted | `429 rate_limited` before SSE opens | keep other tabs live; show wait and offer manual reconnect after the delay |
| SSE buffered or blocked by a proxy | no opening event or missing heartbeats | reconnect within the attempt limit, then banner, HTTP snapshots and manual refresh |
| Hub failover (new leader) | stream closes, `hub_not_leader` or `stale_epoch` on HTTP | reconnect with backoff to the new leader; topics resync by cursor; in-flight mutations follow `error.retry` |
| Event buffer overrun | `resync_required` or `lagged` | refetch snapshot, rejoin |
| Session expired mid-action | `401 session_expired` | popup re-auth; recheck intent and authority per §17.6; no automatic resend |
| UI too old | `min_ui_version` | blocking reload dialog |
| Malicious content in output | sanitisation, CSP | content rendered inert; the browser blocks violations locally without sending reports |
| Large log or table | volume targets | virtualisation and server paging |

## 17.15 Acceptance

1. `docs/spec/17-web-ui.md` lists every UI building block with a provenance line, and chapter 3
   has the same rows; no LiveView row remains in the current table.
2. CI verifies the pinned release digest and a diff-free client regeneration; no hand-written API types.
3. `oasdiff breaking` runs in hub CI and fails on a breaking change inside `/api/v1`.
4. Compatibility smoke passes for UI R × hub R, UI R × hub R−1 and UI R−1 × hub R.
5. A search of the built bundle and the browser storage after a full journey finds no IdP token, no
   turn token and no session id outside the `HttpOnly` cookie.
6. Every mutating request without a valid `x-csrf-token` is rejected with 403.
7. End-to-end scenarios 1–12 of 17.11 pass; scenario 2 shows one accepted answer per card in audit, including distinct cards for authorized retries.
8. Volume targets of 17.5.5 are met in the nightly volume run.
9. axe-core reports no level A or AA violation on any screen state.
10. The sanitisation corpus produces no executable markup; CSP has no `'unsafe-eval'` and no
    `'unsafe-inline'` in `script-src`.
11. No component code in the UI applies an optimistic update to the controls listed in 17.8 rule 1
    (lint rule plus review checklist).
12. Playwright records only same-origin API and asset requests. Verify the separate top-level OIDC navigation to the configured IdP; never send it application data.

## 17.16 Decision records

Created: [ADR-0036](../adr/0036-web-ui-vue-nuxt-pinia.md) — web UI on Vue 3, Nuxt and Pinia as
a separate SPA (owner decision of 20 December 2026).
Used: [ADR-0018](../adr/0018-hub-and-ui-elixir-liveview.md) (backend; UI part
superseded by ADR-0036), [ADR-0021](../adr/0021-fully-open-source.md),
[ADR-0034](../adr/0034-approval-card-and-scopes.md),
[ADR-0035](../adr/0035-provenance-modes.md).
