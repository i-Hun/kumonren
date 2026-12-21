# 19. Kumoren Workspace

A surface of the one [`kumoren-ui`](17-web-ui.md) SPA served by the Hub; no new repository, installer, runtime, scheduler, second client or delivery unit ([§18](18-repositories.md)).

## 19.1 Product boundaries and provenance

|Surface|Owns|
|---|---|
|Agent Planner|one private board per agent, partitioned by caller context: priorities, dependencies, WIP limits, deferred work, eligible automatic starts|
|Schedules|trigger definitions, occurrences: accessible crons, next run, history ([§5.8](05-identity-and-security.md#58-offline-grants-and-schedules))|
|Kumoren Workspace|projects, linked sessions, attention queue, inspection, intervention, handoff, experiment log|
|Team board|addressed assignments, threads, result returns between people and agents, human review (§7.6 BOARD)|

- Planner and Team board separate; neither mirrors the other. Project link is no grant, mount or file share; `/work` and snapshots are not projects.
- Provenance: [§3.2](03-components.md#32-full-provenance-table); Team board model per [ADR-0017](../adr/0017-task-workspace.md).

## 19.2 Specialists, projects and sessions

Agent: persistent specialist, own Planner; closing a session retires nothing. Project ↔ agent many-to-many; unlinking deletes, revokes, cancels nothing. Session: one agent, one project; same identity across wait, wake, reconnect; not a runtime actor. One turn per agent ([§4](04-planes-and-contracts.md)); show why work waits.

## 19.3 Screen 24 — Kumoren Workspace

Pivot by project or agent keeps selection, creates no work. Needs attention: each session once; expiring decisions first, then oldest; reading resolves nothing; inaccessible sessions absent from badges, search, notifications. Detail: principal, payer, actual model, cost, outputs; no hidden reasoning.

|Action|Contract|
|---|---|
|Observe|authorized snapshot plus [stream](17-web-ui.md); cursor reconnect or refetch, never relaunch|
|Correct|versioned instruction for next input boundary, consumed once by mutation ID and expected version; stale or missed boundary rejected, never forwarded|
|Approve or deny|original approval, rechecked ([§5.9](05-identity-and-security.md#59-approvals)); correction is not consent|
|Stop|fence this session's inputs, cancel its turn and jobs; keep committed effects; never stop a sibling|
|Handoff|one authorized output version to a named session (§19.5); starts no turn|

Offline: mutations disabled; without fresh authority clear protected detail, keep an unavailable shell. Stream gap or unknown outcome: reconcile with Hub before retry; never queue local approvals.

## 19.4 Walkthrough — Daily comparison

1. `card` schedule occurrence ([§5.8](05-identity-and-security.md#58-offline-grants-and-schedules)) creates one private Planner card; `job` goes to [§10](10-models-and-compute.md). Use occurrence's actual card ref only with fresh card read access, never inferred from instruction text. 2. Manual cards need Start; "Open in Workspace" executes nothing. 3. Analyst and Reviewer launch independently, own admissions; no card data crosses. 4. Answer, handoff, Stop touch one session. 5. Publishing creates a new board item with human owner and reviewer, no backlink; declining leaves no trace.

## 19.5 Authority, delivery and audit

- `Authorizer` checks each action; recheck at use and delivery; no browser-to-pod path.
- One durable claim per card run: unique `(card_id, run_intent_id)`, principal, grant, model, payer, maximum, §10 admission, queue insert in one [§4.11.4](04-planes-and-contracts.md#4114-oban-under-leadership) transaction; identical retries find it, conflicts fail.
- Launch needs human Start or offline grant (personal: owner); creating a card or [BOARD](07-team-agents-and-tasks.md#762-rules) assignment never delegates launch grant or budget. Only explicit new intent advances the slot.
- Stop fences future work; [§4.14](04-planes-and-contracts.md#414-reconciliation-on-unknown-outcome) resolves ambiguous handoff; no redelivery without proof.
- Handoff transfers one approved, scanned, immutable artifact with provenance and taint; recipient treats it as data.
- No asynchronous agent launch; [§7.4](07-team-agents-and-tasks.md#74-synchronous-delegation-closes-b02) only. Audit uses restricted references, no payloads.

## 19.6 Execution and inspection

- v1 runs only in the managed sandbox; isolated Git worktree per job; no shared writable state; inputs only declared artifacts or a committed `job_input`, never a live agent volume. Local or third-party execution: later.
- Viewers inert, read-only: no apply, shell, macros, live kernel or site; unsupported formats show metadata.
- [ADR-0025](../adr/0025-terminal-file-boundary.md) and [§6.2](06-hermes-lifecycle.md#62-pod-composition) apply; missing terminal → `terminal_unavailable`, no substitute.

## 19.7 Experiment log and reusable skills

Access-filtered project log, not memory or audit. Lessons go through the memory port ([§8](08-memory-and-knowledge.md)). Skills: sanitized draft, human review, digest-bound [registry](09-registry-skills-mcp.md) eval gate.

## 19.8 Acceptance and final review

Part of the [final review](16-acceptance-and-release.md); check Hub records, not buttons.

|Test|Pass when|
|---|---|
|WS-01 Navigation|pivot project → agent → project, reopen waiting session: same IDs, selection, no new turn; Team board, filesystem distinct; row revoked before pivot: cleared, refetched, no cached detail|
|WS-02 Scheduling|same text as `card` vs `job`: one private card, no direct run or charge vs one job, no card; replay across restart, lost ACK after commit, timezone change, DST gap/fold, failover: no duplicate, same occurrence ID, UTC instant, operation key; queue failure rolls back; missing template, mixed or unknown targets rejected; grant disabled or IdP lost: no unchecked effect; manual card: zero turns, jobs, ledger holds; crash before Start: same waiting card|
|WS-03 Planner|only eligible work auto-starts; automatic claim vs manual launch, double click, lost reply: one card run, one charge; opening Atlas starts nothing; launch authority revoked after creation: no automatic start or charge; WIP limit one enforced, then released; conflicting payers, models, maxima: only winner binding in ledger and queue; kill before and after commit|
|WS-04 Parallelism|Analyst, Reviewer overlap with separate admissions, ledger bindings; no simultaneous Analyst turns; denied second launch leaves first intact; one of two queued decisions expires: no approval or duplicate resume|
|WS-05 Steering|wait surfaced once; double correction across event gap: one acknowledged input on intended session; stale approval race: no implicit approval; session switch or turn closed before consumption: no misdelivery; keyboard focus return; offline controls disabled|
|WS-06 Stop|queued, active, job-waiting work: real terminal outcome, no resume from late events, no duplicate settlement, sibling untouched; Stop after dispatch, lost ACK: maximum retained until receipt, reconciled once, never resumed|
|WS-07 Handoff|approved aggregate delivered once; substituted digest, recipient or revoked source, replay after failover, agent-initiated launch: no delivery, turn or asynchronous call; lost ACK, probe denied then restored: pending until receipt, no duplicate; `AT-B02` separately|
|WS-08 Privacy|observer control, unrelated direct reads denied; mid-stream revoke: no rows, counts, snippets, cached detail, downloads; old links, stream replay rechecked; publish only approved summary, no Planner link, execution or inherited approval; offline → Back, notifications, messenger text, replay, range fetch after revoke: no protected bytes or metadata|
|WS-09 Isolation|same path edited in two jobs at one commit: independent diffs, clean retry, no shared writes; link escape, private home, loopback, local or third-party requests denied, no fallback; §6 warm A→B, multi-caller restore: no team/service shell or shared writable state; missing terminal → `terminal_unavailable`, zero substitute jobs|
|WS-10 Outputs|every §19.6 format with executable content, secrets, oversized, expired samples: inert previews or explicit omissions, quarantine enforced, no shell, kernel or browser session; unsupported types metadata only; view permission grants no tool|
|WS-11 Learning|restricted draft, failing eval refused; clean passing version published; digest binding, team resolution, rollback without private recall; memory contract passes with test adapter; digest changed between eval and promotion or dependency restricted after review: label unchanged|
|WS-12 Audit|occurrence, both launches, correction, denial, handoff, Stop, publication rebuilt from restricted references; job outcomes, costs match; no private payload in audit or board; public reader finds no private correlation ID via board, links, export, search|
