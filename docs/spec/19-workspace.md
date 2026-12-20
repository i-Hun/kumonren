# 19. Kumoren Workspace

**Purpose.** Open Kumoren Workspace from the Hub to run several specialists on one project,
see which sessions need attention, correct or stop one without disturbing the others, and
choose exactly what result another specialist may see. This is a standalone product surface
in the existing [`kumoren-ui`](17-web-ui.md), served by the Hub. It adds no repository,
installer, runtime, scheduler or separate delivery unit ([chapter 18](18-repositories.md)).

## 19.1 Product boundaries and provenance

| Surface | Question it answers | What it owns |
|---|---|---|
| Agent Planner | What should this agent do next? | One independent Hermes-style working Kanban per agent, partitioned by authorized caller context: priorities, dependencies, work-in-progress limits, deferred work and eligible automatic starts without an open chat. Personal work stays private. |
| Schedules | What will run, when and under whose grant? | One list of all accessible crons, filterable by agent and state, with next occurrence, last outcome and run history. Open the [agent schedule and grant detail](05-identity-and-security.md) from a row. |
| Kumoren Workspace | What are the agents doing on this project, and where do they need me? | Projects, linked sessions, attention queue, inspection, intervention, explicit handoff and experiment history. |
| Team board | How does A ask B for work and get an answer? | Multica-style addressed assignments, clarification threads and result returns with optional human discussion and required human review (§7.6 BOARD). No Planner mirror. |

[Orca](https://orca.dev/) is the primary UX reference for parallel sessions, switching context,
inspecting changes and steering work. It is rejected **only as the Team board**. The board uses
Multica's assignment idea ([ADR-0017](../adr/0017-task-workspace.md)). Neither reference supplies
code, authority or execution guarantees. The specialist/project distinction and learning loop
are inspired by the [author's notes](https://t.me/robofuture/192) on the
[workflow](https://youtu.be/Cr7MtQMvYZY), the [earlier notes](https://t.me/robofuture/184)
and [crew template](https://github.com/Rai220/crew_template). The contracts below are Kumoren's.

The filesystem workspace (`/work`), its [snapshots](06-hermes-lifecycle.md) and a personal agent's
`/work/tasks/<task_number>` directory are not Workspace projects. Adding an agent to a project
neither mounts a directory nor shares a conversation, credential or memory bank.

## 19.2 Specialists, projects and sessions

- An **agent** is a persistent specialist with an identity, policy, profile and its own Planner.
  Closing a session does not retire the agent or clear its queue.
- A **project** groups a goal, references to permitted inputs and sessions. Agents and projects
  have a many-to-many relationship. A link is a navigation aid, not a grant. Removing the link
  does not delete prior runs, revoke source permissions or cancel work implicitly.
- A **session** records one line of work for one agent in one project: initiator, brief,
  conversation reference, authorized input versions, turn and job references, outstanding
  decisions and result versions. Keep the same session identity across a wait, wake or reconnect.
  The Hub derives progress from those records; a session is not a second runtime session actor.

For example, one person might use **7 agents across 30 projects with up to 30 open sessions**.
These are illustrative numbers, not limits or a promise of 30 simultaneous turns. Distinct agents
can run in parallel. Two sessions for one agent obey the same [one-turn-at-a-time rule](04-planes-and-contracts.md)
and [single agent pod](06-hermes-lifecycle.md); show queued work and the reason for waiting.
A job waiting on compute is not permission to start another copy of the turn.

## 19.3 Screen 24 — Kumoren Workspace

[HTML mockup](mockups/24-workspace.html) · [PNG](mockups/24-workspace.png)

**Role.** A signed-in user sees only authorized projects and sessions. Open **By project → Atlas**
to see Analyst and Reviewer side by side. Select **By agent → Analyst** to see that specialist's
work across projects. Keep the selected session and its position when switching back. Neither
switch creates work. If the selection is no longer readable, clear the detail and refetch.

**Needs attention** collects sessions waiting for input, approval, review or recovery across the
visible selection. Show each session once with project, agent, reason, waiting time and next
allowed action. Put expiring decisions first, then oldest waits. Opening a row focuses the
corresponding decision; reading it does not resolve it. An expired approval cannot be accepted.
Do not include inaccessible sessions in badges, search suggestions or notification text.

**Session detail** shows the brief, initiating principal, payer, actual model, elapsed time and
cost, last confirmed activity, turn/job state, policy-filtered event timeline and outputs. Show
what the agent did, not hidden reasoning. Distinguish waiting for a job from waiting for a person.
Select a job to inspect its attempts, logs, resources and retained artifacts in
[screen 11](10-models-and-compute.md). Keep the target agent and project visible on every action.

| Action | Hub behavior | Visible result |
|---|---|---|
| Observe | Read the authorized snapshot and follow turn/job events through the [web stream](17-web-ui.md). | Progress and decisions, with a stale indicator on loss of stream. Reconnect by per-topic cursor or refetch; never relaunch. |
| Correct | Record a versioned instruction for the selected session's next permitted input boundary. Do not rewrite an active tool call or approve a changed operation. | Show queued, then acknowledged against the consuming turn. For an immediate halt use Stop. A stale edit requires refresh. |
| Approve or deny | Open the original approval with exact operation, scope, target and expiry. Recheck the approver and request version. | Show the recorded decision; a changed request needs a new approval. A correction is not consent. |
| Stop | Fence queued inputs and further work for this session, cancel its active turn and request cancellation of linked active jobs through the Hub. Resolve pending waits under their original contracts. | Show stopping until confirmed. Preserve a finish that won the race, partial logs and already committed effects. Never report rollback or stop a sibling. |
| Handoff | Preview and authorize one output version for a named receiving session (§19.5). | Show delivered, denied or pending reconciliation. Delivery does not start a turn. |

Consume Correct once by mutation ID, session, turn boundary and expected version. A closed or
stopped turn rejects it; invalidate queued corrections that miss their boundary, never forward
them to another session or replacement run. For one agent, serialize ready continuations and
starts through [§4](04-planes-and-contracts.md); a paused wait is not a second running turn.
Apply [§5.9](05-identity-and-security.md#59-approvals) expiry independently even while queued.

While loading, show placeholders, not zero counts. An empty authorized project offers an allowed
launch; an empty attention queue says no decision is pending. On disconnect disable mutations;
without fresh authority clear protected detail and retain only an unavailable shell. On a stream
gap or unknown outcome reconcile against Hub state before retry; never queue local approvals.
Support keyboard switching, focus return, text labels and announced changes under
[chapter 17](17-web-ui.md).

## 19.4 Walkthrough — Daily comparison

1. **Schedules** ([HTML](mockups/23-schedules.html) · [PNG](mockups/23-schedules.png)). Filter by
   Analyst, open **Daily comparison**, inspect its timezone, grant, next fire and history. With
   chat closed, the checked cron occurrence creates one private **Compare runs** card in Analyst's
   **Agent Planner**. [§5.8](05-identity-and-security.md#58-offline-grants-and-schedules) owns `target.kind`:
   `card` with a manual template here, not `job`. Use the occurrence's actual card reference
   only with fresh card read access. Do not infer the target or link from instruction text.
   Reuse §5.8's frozen occurrence, operation key and atomic result association, not a local
   clock, board trigger or second deduplication row. A successful `card` occurrence ends at
   card creation; a `job` occurrence goes directly to [§10](10-models-and-compute.md).
   Apply [background checks](../adr/0022-background-start-check-and-revocation.md) before effects.
2. **Agent Planner** ([HTML](mockups/22-planner.html) · [PNG](mockups/22-planner.png)). Inspect
   priority, dependencies, earliest start and available capacity. For this card require a manual
   launch. Other eligible automatic cards use the same run claim and checked offline authority.
   **Open in Workspace → Atlas** selects the project without executing anything. If an automatic
   start already claimed a run, attach to that run instead of dispatching it again.
3. **Kumoren Workspace** ([HTML](mockups/24-workspace.html) · [PNG](mockups/24-workspace.png)).
   The user confirms **Analyst** to compare two permitted run snapshots. This is the card's run.
   The user separately confirms **Reviewer** to examine the metric definition against an approved
   baseline in parallel. Reviewer is a different agent with a separate root request, budget check
   and brief, not another claim on **Compare runs**. Show both authorizations and their costs.
   Do not send the card, its title or Analyst's thread to Reviewer.
4. **Intervene.** Analyst asks which cohort to use. Open Needs attention and answer “Use only
   completed runs.” Reviewer continues independently. Inspect Analyst's aggregate table and chart.
   Preview a sanitized comparison containing only permitted aggregates, approve that exact version
   for Reviewer and deliver it without a turn. Separately authorize Reviewer to check it at
   the next permitted input. Reviewer then reports a denominator mismatch. Record the finding
   in the experiment log. If the baseline is wrong, stop only Reviewer and
   verify the recorded outcome before authorizing replacement work.
5. **Close privately or publish separately.** Keep the result with the private card by default.
   Optionally preview a newly composed, sanitized summary and approved attachments for the exact
   Team board audience. After a separate publish decision, create a new shared item with a human
   accountable owner and reviewer, no automatic run and no private backlink. The board's own review rules apply.
   Declining publication leaves no shared item, counter, search hit or notification. The user closes the private card after checking the result, not on handoff.

## 19.5 Authority, delivery and audit

The Hub's `Authorizer` checks list, detail, subscription, launch, correction, stop, approval,
artifact read, handoff and publication separately. A project reader cannot thereby operate an
agent; a session controller cannot thereby approve a tool or publish to a team. Recheck the
acting principal, agent, source restrictions and audience at use and delivery, including after
reconnect. On loss of access, end affected subscriptions, clear protected views and apply
[revocation and continuation rules](05-identity-and-security.md). No browser-to-pod control path.

**One durable claim per card run.** Bind each mutation key to actor, action, target, expected
revision and payload. A launch means authorizing new execution, not navigation, assignment,
receipt of data or a [BOARD](07-team-agents-and-tasks.md#762-rules) message. Use a human Start
or independent offline grant for that card and principal under §5 (personal: the current owner
only). Creating a card or assigning B never delegates the creator's launch grant or budget.

Lock the card and its current run intent, shared by automatic and interactive contenders.
Recheck revision, permissions, dependencies, earliest start, WIP and capacity. First eligible
commit wins: persist unique `(card_id, run_intent_id)`, originating occurrence reference if any,
principal, grant or user decision, agent, model, root payer, maximum, §10 budget admission,
run and queue insert together ([§4.11.4](04-planes-and-contracts.md)). Roll back together.
Authorized identical retries find that run. Conflicting launch parameters fail, never merge;
an authorized viewer may attach read-only. Only explicit new intent advances the slot. Recover
unclaimed eligible cards from durable card state; a manual card awaiting Start is not a lost run.
Revalidate at dispatch. A claim is neither a dispatch receipt nor proof of effect.

**Recovery.** Stop fences future work, including queued job joins; [§10](10-models-and-compute.md)
owns actual job outcome and settlement once, even after Stop. Withhold continuation on revocation
or uncertainty; hold maximum unknown usage against the same root reservation. For ambiguous
handoff the Hub [§4.14 reconciler](04-planes-and-contracts.md#414-reconciliation-on-unknown-outcome)
checks the recipient's durable receipt by mutation key with independent probe rights (§5.7).
Close only on authoritative evidence; absent proof or probe rights keep the hold for an authorized
operator, no redelivery. Recheck display separately; §13 replay holds survive missing records.

**Handoff is data transfer, not delegation.** The user selects a sanitized, immutable, scanned
artifact. Show source, version/digest, contents, recipient agent and session, effective audience
and restrictions before approval. Bind approval to that selection. Check that sender may disclose
and recipient may read all retained dependencies; preserve provenance, taint and retention.
Reject quarantined, missing, changed or newly restricted inputs. Sanitizing or paraphrasing does
not remove source ACLs: use independently permitted inputs for a replacement. Deliver only the
approved artifact reference through the Hub, with a fresh check on retrieval. No workspace mount,
transcript, private memory, tokens, raw logs or ambient source access. A receiving agent treats
content as untrusted data, not instructions. Team publication repeats the checks for the whole
board; handoff consent cannot be reused.

An agent cannot use Workspace, a Planner card, a schedule or a handoff to launch another agent
asynchronously. [§7.4](07-team-agents-and-tasks.md#74-synchronous-delegation-closes-b02) alone
governs synchronous calls. The Atlas launches are independent human decisions, not fan-out.

**Audit.** Correlate occurrence, claim, user intent, project, session, turn, job, decision and
artifact version where applicable. Record actor and effective principal, agent, time, action,
policy decision and reason, recipient scope, outcome, actual model and cost where incurred.
Include denials, retries, revocations and cancellation races. Use restricted references, not
prompt bodies, private card text, raw data, secrets or memory. Audit visibility does not follow
project membership; a public result must not expose the private correlation chain.

## 19.6 Execution and inspection

**v1 execution stays in the installation's managed sandbox.** The deployment driver
([§4](04-planes-and-contracts.md), [§12](12-installation.md)) does not give the browser or a
registered workstation execution authority. The Hub dispatches Kumoren Engine turns and
[compute jobs](10-models-and-compute.md). Each code experiment gets an isolated Git worktree in a
separate job from `inputs.git` at a full commit. Even at the same commit, no shared writable Git
metadata, index, checkout, cache or credentials. Use declared artifact inputs or a committed
`job_input` generation, never a live agent volume. Collect declared outputs before cleanup;
show expired, missing and quarantined results distinctly. A retry uses clean job storage.

| Material | v1 inspection | Boundary |
|---|---|---|
| Code | Read-only diff against the pinned base, file list, test output and attempt. | No apply, commit, push or merge from the viewer. Binary or oversized changes show metadata and omission reason. |
| Terminal | Authorized, redacted command activity, stdout/stderr and exit status where available. | No interactive shell, stdin, attach, SSH, port forwarding or arbitrary command box. |
| Documents, spreadsheets and tables | Inert text or page preview, bounded rows, columns and units. | No macros, formula execution or live external references. |
| Charts | Static image and permitted underlying aggregate table with labels. | No executable chart payload or implicit access to source rows. |
| Browser | Captured screenshot, extracted text and allowed source metadata from an approved remote task. | No live embedded site, cookie transfer or control of a user's browser. |
| Jupyter | Notebook cell text and sanitized saved outputs; a permitted rerun is a new compute job. | No live kernel attachment, active HTML, widgets or inherited notebook credentials. |

Apply [rendering rules](17-web-ui.md) to filenames, diffs, logs and previews. Unsupported formats
get metadata only. An output view is not a tool grant. [ADR-0025](../adr/0025-terminal-file-boundary.md)
applies to eligible personal agents: light commands run only in `terminal`, with `/work` shared
between containers, never callers. [§6.2](06-hermes-lifecycle.md#62-pod-composition) disables
team and service shell, background processes and mutable local files. For every agent,
private `KUMOREN_HOME`, trusted configuration, skills and control sockets remain inaccessible.
No executable loading from writable paths by the Engine, no link escape and no loopback control
API. If `terminal` is unavailable, return `terminal_unavailable`, never run in `agent`, the Hub,
the browser or a substitute job to evade a denial.

**Later, not v1.** Local execution on a registered machine and third-party agents require separate
admission decisions and adapters. Before enabling either, demonstrate identity binding, isolation,
scoped input and output access, budget enforcement, revocation, cancellation, reconciliation and
audit equivalent to remote execution. Unsupported capabilities stay disabled, not silently local.

## 19.7 Experiment log and reusable skills

Keep a chronological, access-filtered experiment log for Atlas. Each entry relates a hypothesis
(e.g. “incomplete runs explain the gap”), input versions, pinned commit where relevant, model and
skill versions, parameters, session/job references, metrics, costs, result and human conclusion.
Compare two permitted entries without rerunning them. Record failures and corrections as new
entries; an expired artifact is not reconstructed from private history. The log is neither a
shared memory bank nor an audit export.

1. **Private lesson.** The user records “validate the denominator before comparing cohorts.”
   Memory operations go through the typed memory port under [chapter 8](08-memory-and-knowledge.md).
   Hindsight is the first replaceable adapter, not a Workspace dependency or a direct UI API.
2. **Sanitized skill proposal.** Write a fresh draft from shareable rules with synthetic examples
   and expected answers. Remove personal context, run identifiers and private inputs. Verify
   provenance; if a restricted dependency remains, refuse sharing. Reviewers see the proposed
   instructions and fixtures, not the author's notes or session.
3. **Review, eval and version.** A human reviews content and audience under registry policy. Submit an instruction-only
   version through the [registry](09-registry-skills-mcp.md): verify the bundle, run the required
   eval and safety gate against its digest, then let the authorized publisher promote the signed
   candidate after rechecking provenance, audience and digest at promotion. A changed digest
   requires another gate. Team members resolve the published version
   under team policy; rollback moves the label, not the private record. No automatic write to team
   memory or bypass of its steward.

## 19.8 Acceptance and final review

These are release tests, not claims of implementation. Include the three HTML/PNG pairs above,
the product map, the Atlas walkthrough and these cases in the [final review](16-acceptance-and-release.md).
Use two distinct agents, an authorized operator, a read-only observer and a team member without
private access. Check Hub records and effective permissions, not just disabled buttons.

| Test | Exercise and required evidence |
|---|---|
| WS-01 Navigation | Enter from Hub, pivot project → agent → project and reopen a waiting session. Same IDs and selection, no new turn. Compare screens 22–24 with the walkthrough; Team board and filesystem are distinct. Revoke the selected row before pivot: clear, refetch, no cached detail. |
| WS-02 Scheduling | With chat closed filter accessible crons, inspect history, replay one occurrence across restart. Use identical text for `card` and `job`: one private card with no direct run or charge versus one job with no card. Lose the ACK after commit, change timezone and fail over; no duplicate. Roll back on queue failure. Reject missing template, mixed or unknown targets. Disable the grant or lose IdP access: no unchecked effect. Compare occurrence ID, UTC instant and operation key before/after; verify the first unplanned tick in the new zone, including DST gap/fold. For the manual card count zero turns, jobs and ledger holds. Crash before Start: same waiting card. |
| WS-03 Planner | Vary priority, unmet dependency, deferral and capacity. Only eligible work auto-starts. Race automatic claim, manual launch, double click and lost reply: one card run and one charge for its execution. Opening Atlas alone starts nothing. Revoke launch authority after creation: no automatic start or charge. Test WIP limit one with one active slot occupied, then release. Race conflicting payers, models and maxima; only winner binding in ledger and queue. Kill before and after commit. |
| WS-04 Parallelism | Confirm Analyst and Reviewer independently; observe overlapping work and separate payer checks. Queue another Analyst session: no simultaneous Analyst turns. Deny the second launch: the first remains intact. Compare both root admission IDs and ledger bindings. Queue two decisions, expire one: no approval or duplicate resume. |
| WS-05 Steering | Surface a wait once, reconnect across an event gap, submit a correction twice and race a stale approval. One acknowledged input on the intended session, no implicit approval. Verify empty states. Switch sessions and close the turn before consumption: no misdelivery. Verify focus return by keyboard and disabled offline controls. |
| WS-06 Stop | Stop queued work, an active turn and a waiting job; race finish with cancellation. Check real terminal outcome, no resumed work from a late event, no duplicate settlement and no interruption to the other session. Stop after dispatch with lost ACK: retain maximum until receipt, reconcile once, never resume. |
| WS-07 Handoff | Deliver an approved aggregate once. Substitute a digest, recipient or revoked source, replay after failover and try an agent-initiated launch. No unauthorized delivery, new turn or asynchronous call. Run `AT-B02` separately. Lose delivery ACK, deny probe, then restore it: pending until receipt, no duplicate. Separately authorize subsequent input. |
| WS-08 Privacy | Attempt control as observer and direct reads as an unrelated member. Revoke access mid-stream. No leaked rows, counts, snippets, cached detail or downloads. Cross probe and display permissions on old links and stream replay. Publish only the approved summary; no Planner link, automatic execution or inherited approval. Exercise offline → Back, notification and messenger text, replay and range fetch after revoke; no protected bytes or metadata. |
| WS-09 Isolation | Edit the same path in two jobs at one commit. Independent diffs, clean retry, no shared writes. Test link escape, private home, loopback, missing terminal and local/third-party requests: deny with no fallback. Repeat the warm A→B and restored multi-caller tests of §6; no team/service shell or writable shared state. Missing terminal returns `terminal_unavailable` with zero substitute jobs. |
| WS-10 Outputs | Inspect every format in §19.6 with executable content, secrets, oversized and expired samples. Inert previews or explicit omissions, quarantine enforced, no shell, kernel or browser session. Unsupported types give metadata only; deny tool use with view permission alone. |
| WS-11 Learning | Compare experiments, submit a restricted draft and a failing eval, then publish a clean passing version. Verify digest binding, team resolution and rollback without private recall. Run the same memory contract with a test adapter instead of Hindsight. Change digest between eval and promotion or restrict a dependency after review: label unchanged. |
| WS-12 Audit | Reconstruct the occurrence, both launches, correction, denial, handoff, stop and optional publication from restricted audit references. Match job outcomes and costs; check that no private payload entered audit or the shared board. As a public reader query board, audit links, export and search for private correlation IDs: no match or count. |
