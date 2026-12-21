# 19. Kumoren Workspace

Workspace is a surface of the one [`kumoren-ui`](17-web-ui.md) SPA, served by the Hub; it adds no repository, installer, runtime, scheduler, second client or delivery unit ([§18](18-repositories.md)).

## 19.1 Product boundaries and provenance

|Surface|Owns|
|---|---|
|Agent Planner|One private working board per agent, partitioned by caller context: priorities, dependencies, WIP limits, deferred work, eligible automatic starts.|
|Schedules|Trigger definitions and occurrences: accessible crons, next run, history ([§5.8](05-identity-and-security.md#58-offline-grants-and-schedules)).|
|Kumoren Workspace|Projects, linked sessions, attention queue, inspection, intervention, handoff, experiment log.|
|Team board|Addressed assignments, threads and result returns between people and agents, with human review (§7.6 BOARD).|

- Planner and Team board are separate; neither mirrors the other.
- A project link is not a grant, mount or file share; `/work` and snapshots are not projects.
- Provenance: [§3.2](03-components.md#32-full-provenance-table); Team board model per [ADR-0017](../adr/0017-task-workspace.md).

## 19.2 Specialists, projects and sessions

- Agent: persistent specialist with its own Planner; closing a session retires nothing.
- Project ↔ agent is many-to-many; unlinking deletes, revokes and cancels nothing.
- Session: one agent, one project; same identity across wait, wake, reconnect; not a runtime actor.
- One turn per agent ([§4](04-planes-and-contracts.md)); show why work waits.

## 19.3 Screen 24 — Kumoren Workspace

- Pivot by project or agent; keeps selection; creates no work.
- Needs attention: each session once; expiring decisions first, then oldest; reading resolves nothing; inaccessible sessions absent from badges, search, notifications.
- Detail: principal, payer, actual model, cost, outputs; no hidden reasoning.

|Action|Contract|
|---|---|
|Observe|Authorized snapshot plus [stream](17-web-ui.md); cursor reconnect or refetch, never relaunch.|
|Correct|Versioned instruction for the next input boundary, consumed once by mutation ID and expected version; stale or missed boundary rejected, never forwarded.|
|Approve or deny|Original approval, rechecked ([§5.9](05-identity-and-security.md#59-approvals)); a correction is not consent.|
|Stop|Fence this session's inputs, cancel its turn and jobs; keep committed effects; never stop a sibling.|
|Handoff|One authorized output version to a named session (§19.5); starts no turn.|

Offline: mutations disabled, detail cleared.

## 19.4 Walkthrough — Daily comparison

1. A `card` schedule occurrence ([§5.8](05-identity-and-security.md#58-offline-grants-and-schedules)) creates one private Planner card; `job` goes to [§10](10-models-and-compute.md).
2. Manual cards need Start; "Open in Workspace" executes nothing.
3. Analyst and Reviewer launch independently, each with own admission; no card data crosses.
4. Answer, handoff, Stop touch one session.
5. Publishing creates a new board item with human owner and reviewer, no backlink; declining leaves no trace.

## 19.5 Authority, delivery and audit

- `Authorizer` checks each action separately; recheck at use and delivery; no browser-to-pod path.
- One durable claim per card run: unique `(card_id, run_intent_id)`, principal, grant, model, payer, maximum, §10 admission, queue insert in one [§4.11.4](04-planes-and-contracts.md#4114-oban-under-leadership) transaction; identical retries find it; conflicts fail.
- Launch needs human Start or offline grant (personal: owner); [BOARD](07-team-agents-and-tasks.md#762-rules) assignment delegates nothing.
- Stop fences future work; [§4.14](04-planes-and-contracts.md#414-reconciliation-on-unknown-outcome) resolves ambiguous handoff; no redelivery without proof.
- Handoff transfers one approved, scanned, immutable artifact with provenance and taint; recipient treats it as data.
- No asynchronous agent launch; [§7.4](07-team-agents-and-tasks.md#74-synchronous-delegation-closes-b02) only.
- Audit uses restricted references, no payloads.

## 19.6 Execution and inspection

- v1 runs only in the managed sandbox; isolated Git worktree per job; no shared writable state.
- Viewers are read-only and inert: no apply, shell, macros, live kernel or live site; unsupported formats show metadata.
- [ADR-0025](../adr/0025-terminal-file-boundary.md) and [§6.2](06-hermes-lifecycle.md#62-pod-composition) apply; missing terminal → `terminal_unavailable`, no substitute.
- Local or third-party execution: later.

## 19.7 Experiment log and reusable skills

- Access-filtered project log; not memory or audit.
- Lessons go through the memory port ([§8](08-memory-and-knowledge.md)).
- Skills: sanitized draft, human review, digest-bound [registry](09-registry-skills-mcp.md) eval gate.

## 19.8 Acceptance and final review

Part of the [final review](16-acceptance-and-release.md); check Hub records, not buttons.

|Test|Pass when|
|---|---|
|WS-01 Navigation|Pivots keep IDs, start nothing.|
|WS-02 Scheduling|`card` vs `job` distinct; replay, timezone, DST, failover: no duplicate.|
|WS-03 Planner|One run, one charge; WIP enforced.|
|WS-04 Parallelism|Separate admissions; no simultaneous same-agent turns.|
|WS-05 Steering|One correction on the intended session; no implicit approval.|
|WS-06 Stop|Real outcome, no duplicate settlement, sibling untouched.|
|WS-07 Handoff|One delivery; substitutions denied; `AT-B02` separately.|
|WS-08 Privacy|No leaked rows, counts or bytes after revoke.|
|WS-09 Isolation|Independent diffs; escapes denied; `terminal_unavailable`.|
|WS-10 Outputs|Inert previews; quarantine enforced.|
|WS-11 Learning|Digest-bound publish; rollback; test adapter works.|
|WS-12 Audit|Full reconstruction; no private payloads.|
