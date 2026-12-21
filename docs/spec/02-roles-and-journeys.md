# 2. Roles, user journeys, navigation, first result, failure, recovery, accessibility

## 2.1 Roles

UI shows the union of roles; the `Authorizer` checks each action.

|Role|Can|Cannot|
|---|---|---|
|Member (mapped IdP group)|own agent, chat, model choice, own approvals, own teams' agents, proposals, tasks, own export/delete|others' personal data; team settings; publish memory|
|Team admin|team/service agents, grants, budget, runtime pin, group mapping|approve memory unless steward; exceed platform limit|
|Steward (one per team or domain)|decide `t:` proposals; publish domain pages|write `t:` directly; read `u:` or others' `ta:`|
|Service agent owner|its approvals, credentials, suspension|keep it running after own revocation|
|Platform admin|install, upgrade, settings, endpoints, rollout, quotas, backups|read content outside break-glass|
|Auditor|search, export masked audit|unmask; change anything|
|Break-glass operator|time-boxed read, distinct approver ([§5.12](05-identity-and-security.md#512-audit-and-break-glass))|read silently|

Personal agents are never delegation targets; team agents keep `ta:` per caller; service agents suspend when their owner is revoked.

## 2.2 Building blocks named in this chapter

See [§3.2](03-components.md#32-full-provenance-table).

## 2.3 Navigation

- Unusable items are hidden; direct links show denial, reason and whom to ask.
- Screens 04–24 belong to §5–§10, §12 and §19.
- Team switch changes scope, not identity.
- Mattermost links back and never shows what the web denies.

### 2.3.1 API naming used in this chapter

UI calls `/api/v1` plus one SSE stream ([§4](04-planes-and-contracts.md)); actions use `:verb`; mutations carry a retry-stable operation key granting nothing.

## 2.4 The first result

Sign in → useful answer ([ADR-0019](../adr/0019-review-items-and-v1-guards.md)); no default model.

1. OIDC with PKCE; person upserted by `(iss, sub)`; unmapped groups ignored.
2. Personal agent and `u:<person>` created idempotently; no pod.
3. Optional Mattermost OAuth.
4. Explicit model allowed by the selected team.
5. First message wakes an empty snapshot; the answer streams with reservation, cost and route.

Pilot members succeed day one unaided ([§15](15-pilot-and-rollout.md)).

## 2.5 Screen: sign-in

- Shows issuer, client id, group → team → role table; no password.
- API: `/auth/login`, `/auth/callback`, `/auth/logout`, `/api/v1/me`, `/api/v1/me/teams`, `/api/v1/me/links/mattermost`.
- No mapped group: denial, audit only. IdP timeout 10 s: no partial state. Expiry ([§5.5.1](05-identity-and-security.md#551-web-and-messenger-sessions)): re-authorize; drafts kept.
- Mapping recomputed each sign-in; group loss removes roles (§5.5.2).

## 2.6 Screen: home

- Shows agent state, snapshot generation, unsaved-files warning (from the manifest), usage, approvals, "Your data".
- Wake, save, export ([§8.11](08-memory-and-knowledge.md#811-export)), delete with typed confirmation ([§8.10](08-memory-and-knowledge.md#810-forget-deletion-and-erasure)). Opening Planner, Schedules or Workspace dispatches nothing.
- Two failed wakes: snapshot kept; admins fix the team pin (§6).
- Several teams: choose one before the model; it binds profile, models, payer; no union; change needs a new root.
- Ask to save before jobs.
- Mixed snapshot: deliver verified permitted sessions only; notify omissions without revealing them.
- Delete states audit and backup retention limits.

## 2.7 Screen: chat

- Shows model, route, tokens, cost, reservation, tool blocks, Stop.
- API: `…/messages`, `…/events?after={seq}`, `turns/{id}:cancel`, `…/model`.
- Proven unbilled 429: same route, never another model. Reconnect resumes by sequence; approvals not re-sent.
- Final charges on settlement (§10.7); durable waits end in a checkpoint.

## 2.8 Journeys

|Id|Actor|Trigger|Outcome|Acceptance|
|---|---|---|---|---|
|J1|new member|pilot invite|answer with model and cost; next-day recall|2.12-1|
|J2|member|action needing approval|one decision ([§5.9](05-identity-and-security.md#59-approvals)); unknowns reconciled ([§4.14](04-planes-and-contracts.md#414-reconciliation-on-unknown-outcome))|2.12-3|
|J3|member|heavy compute|one result, one continuation ([§10.14](10-models-and-compute.md#1014-job--checkpoint-join-b07))|AT-B07|
|J4|team member|Mattermost thread|narrowed, caller-paid chain ([§7.4](07-team-agents-and-tasks.md#74-synchronous-delegation-closes-b02))|AT-B02|
|J5|member, steward|propose a fact|recall only after approval ([§8.6](08-memory-and-knowledge.md#86-single-steward-and-proposals))|§8|
|J6|member, IdP|daily schedule|no duplicates; revocation ([§5.8](05-identity-and-security.md#58-offline-grants-and-schedules))|2.12-8|
|J7|member|export or delete|nothing found after erasure|2.12-7|
|J8|IdP|group removed|no team recall; past reads not revoked|2.12-6|
|J9|team admin|tool or budget|applied at wake, audited|2.12-6|
|J10|platform admin|install or release|same CLI and Helm checks; RPO/RTO measured ([§12](12-installation.md), [§13](13-operations-and-recovery.md))|§12|
|J11|auditor|unexpected action|chain rebuilt without content|2.12-6|

## 2.9 Role, screen, permission matrix

M member, TA team admin, S steward, SO service owner, PA platform admin, AU auditor.

|Screen|Roles|Action|Negative test|
|---|---|---|---|
|01-login|anyone|`session.create`|unmapped: no agent|
|02-home|M|`data.erase`|A cannot erase B|
|03-chat|M|`turn.create`|no foreign conversation|
|04-model-select|M|`model.select`|off-policy refused; no default|
|05-approval|M, SO, TA|`approval.answer`|outsider, stale, late rejected|
|06-agents|M, TA, PA|`agent.list`|PA sees no content|
|07-team|TA|`team.manage`|budget above limit refused|
|08-delegation|M, AU|`chain.read`|third hop, cycle, personal target denied|
|09-board, 10-task|M, TA|`task.review`|agent cannot accept own result|
|11-job|M|`job.cancel`|no foreign job|
|12-schedules|M, SO, TA|`schedule.write`|revoked person's schedule cancelled|
|13-memory|M|`memory.read`|no foreign `u:`/`ta:`|
|14-steward|S|`memory.approve`|unassigned cannot publish|
|15-knowledge|M|`knowledge.publish`|hidden-source snippet absent|
|16-skills|M, TA|`skill.publish`|no publish without eval|
|17-mcp|M|`credential.revoke`|revoked credentials fail|
|18-quotas|TA, PA|`quota.manage`|M sees own usage only|
|19-audit|AU, PA|`audit.read`|masked without break-glass|
|20-admin-install|PA|`platform.manage`|TA denied|
|21-runtime-rollout|PA, TA|`runtime.pin`|failed-eval pin refused|
|22-planner|M|`planner.start`|read cannot launch|
|23-schedules|M, SO, TA|`schedule.read`|no counts leak|
|24-workspace|M|`workspace.control`|observers cannot act|

## 2.10 Failure and recovery catalogue

Every message names cause, kept state and next action. IdP down: schedules defer, then skip. Endpoint down or budget out: no send; uncertain maximum held (§10.7). Restore digest fails: previous generation. Busy delegate: `target_busy`.

## 2.11 Accessibility

WCAG 2.2 AA: keyboard order, visible focus; `Enter` sends, `Shift+Enter` newline, Stop one key; approval never default-focused; live region per sentence; state text beside colour; 4.5:1 contrast; reduced motion, ≤3 flashes/s; reflow at 400 % and 320 px; 24 px targets; personal time zone; English v1 in one string catalogue; answers keep question language; Mattermost text labels; errors tied to their field. Automated checks on all screens; manual pass on 01–03 and approval.

## 2.12 Acceptance

1. J1 without default model.
2. Unmapped person: nothing created.
3. Reconnect keeps the approval; one decision; second channel "already answered".
4. Ambiguous 429: no resend, maximum held; proven unbilled: same endpoint.
5. Unsaved warning clears after the new manifest.
6. All 2.9 negative tests automated.
7. Erasure survives backup restore; outstanding maximum not reused.
8. IdP disable cancels runs, revokes grants; timeout defers.
9. 2.10 messages reviewed.
10. 2.11 checks pass.
11. WS-01–03, WS-08.

## 2.13 Decision records

Used: [ADR-0005](../adr/0005-access-layer-and-policy-engine.md), [ADR-0017](../adr/0017-task-workspace.md), [ADR-0019](../adr/0019-review-items-and-v1-guards.md), [ADR-0020](../adr/0020-memory-layer.md), [ADR-0035](../adr/0035-provenance-modes.md), [ADR-0036](../adr/0036-web-ui-vue-nuxt-pinia.md). Created: none.
