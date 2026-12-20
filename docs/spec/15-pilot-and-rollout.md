# 15. Pilot and rollout

Purpose: this chapter specifies how Kumoren replaces the pilot team's existing self-built agent
hub without losing state, duplicating actions or widening rights, and how it then grows to about
1,000 employees in waves. The pilot team is the owner's ML team, about 10 people; its messenger is
Mattermost. The chapter closes review B13: inventory, migration with re-authorization and
exclusions, rehearsal on a copy without outbound actions, a frozen cutover with delta transfer and
reconciliation, exactly one sender, event deduplication, and stop and rollback criteria decided by
the pilot lead ([ADR-0033](../adr/0033-pilot-cutover-and-rollback.md)).

## 15.1 Building blocks and provenance

| Building block | Provenance | Used for |
|---|---|---|
| Mattermost — adopt — https://github.com/mattermost/mattermost | adopt (company server, not shipped) | the pilot messenger; bot account, WebSocket events, posts, interactive actions |
| Kumoren Mattermost channel adapter | own, no reference | inbound dedup by post id, outbox with operation keys, sender switch ([chapter 7](07-team-agents-and-tasks.md#78-mattermost-integration)) |
| Migration tool `kumoren migrate` (inventory, import, delta, reconcile, cutover, rollback) | own, no reference | everything in 15.3–15.7 |
| Old-hub export adapter | own, no reference | a small read-only exporter written against the old hub's storage; the old hub is not modified otherwise |

The old hub is called **the old hub** in this chapter. Its internals are not part of Kumoren; the
export adapter reads its data stores and configuration read-only and writes the inventory format
of 15.3.2.

## 15.2 Roles and decision rights

| Role | Who | Rights and duties |
|---|---|---|
| Pilot lead | the head of the pilot team | **decision owner**: approves the inventory, the cutover date, resumption after a stop and every rollback; signs the pilot exit |
| Platform operator | one Kumoren operator, with a named deputy | runs the tool, watches alerts, executes stop and rollback; may switch the new system to `record` mode at once without waiting for a decision |
| Old-hub maintainer | the team member who runs the old hub | exports data, freezes triggers, keeps the old hub restorable until the point of no return |
| Mattermost admin | company messenger admin | creates the Kumoren bot, deactivates or reactivates the old hub's bot and integrations on request |
| Pilot members | about 10 people | confirm their own inventory rows, re-authorize their tools, report problems in the pilot channel |
| Security contact | company security | receives every suspected rights violation within 1 hour |

The pilot lead may delegate a single decision in writing (a message in the pilot channel), but
remains the owner of the outcome. A decision is recorded as an audit event
`pilot.decision` with the decision, reason, time and decider.

## 15.3 Inventory

Require installation-local G2 (§16.2) before inventorying or copying real company data. Use only synthetic fixtures earlier.

### 15.3.1 Classes

The inventory lists every object of the old hub that has an owner, state or an external effect.
Nothing moves that is not in the inventory; everything in the inventory ends in exactly one of
**migrate**, **re-authorize** or **exclude**.

| Class | What is recorded | Default decision | Target in Kumoren |
|---|---|---|---|
| People | account in the old hub, IdP subject, Mattermost user id, team role | migrate (identity is taken from the IdP, not copied) | principal created at first OIDC sign-in; Mattermost link through `/kumoren link` ([chapter 7](07-team-agents-and-tasks.md#781-bot-connection-and-identity)) |
| Agents | name, kind (personal, team, service), owner, purpose, previous model (inventory only) | migrate identity, require explicit allowed model selection before activation; no default | personal agent per person; team agents and service agents with an owner ([chapter 7](07-team-agents-and-tasks.md)) |
| Agent homes | per agent: memory files, notes, skills written by the agent, configuration | data parts migrate; configuration, plugins and hooks excluded | `home` archive of generation 1, validated by the restore rules of [chapter 6](06-hermes-lifecycle.md#63-agent-and-terminal-boundary-closes-b05) |
| Workspaces | files per agent, size, file count | migrate up to `workspace.max_bytes`; larger ones need the owner's choice of what to drop | `work` archive of generation 1, `reason: import` |
| Memory and notes | personal facts, team notes, shared documents | personal → migrate into `u:`; team → migrate as **proposals** to the steward, never directly into `t:` | [chapter 8](08-memory-and-knowledge.md#85-team-agent-private-working-state-ta-closes-b03) |
| Conversation history | transcripts per user and thread | exclude by default; only with recorded consent of every contributor and proven current source access (otherwise exclude the thread), imported as read-only files in `/work/imported/` with owner and source ACLs intersected, never retained into memory automatically | owner's workspace |
| Schedules | cron expression, time zone, owner, target agent, action, last run | migrate as **disabled** schedules; enabled one by one at cutover by the owner, which creates a new offline grant | [chapter 5](05-identity-and-security.md#58-offline-grants-and-schedules) |
| Thread and channel bindings | Mattermost channels and threads the old hub listens to or posts into, with the agent | migrate as channel bindings, created disabled | `PUT /api/v1/teams/{team_id}/channel-bindings/{channel_id}` |
| Integrations and credentials | tools, MCP servers, API tokens, OAuth grants, service accounts | **re-authorize**: no secret is copied; each owner reconnects through OAuth or the vault | [chapter 9](09-registry-skills-mcp.md) |
| Skills and prompts | shared skills, prompt templates | migrate through the registry with an eval gate; unowned ones excluded | registry entries ([chapter 9](09-registry-skills-mcp.md)) |
| In-flight work | running jobs, pending approvals, open tasks | jobs finish or are cancelled before freeze; pending approvals expire at freeze; open tasks migrate to the board | board tasks; approvals re-requested by the user |
| Outbound senders | every bot, webhook, slash command and scheduled script that posts or calls an external system | stay with the old hub until freeze; switched off at freeze | none; Kumoren's adapter is the only sender after cutover |
| Data of people who left | any object whose owner is not active in the IdP | exclude; listed for the pilot lead | none |

### 15.3.2 Inventory format

The inventory is a YAML file per class with one row per object. Mandatory fields:

| Field | Meaning |
|---|---|
| `id` | stable id in the old hub |
| `class` | one of the classes of 15.3.1 |
| `owner` | IdP subject of the responsible person; empty means "no owner" and forces `exclude` |
| `source` | location in the old hub (path, table, key) |
| `size_bytes`, `count` | size and number of items, used for reconciliation |
| `checksum` | SHA-256 over the canonical export of the object |
| `provenance` | source identifiers and ACL dependencies for every imported item, including transcripts and derived data; unknown access means `exclude` |
| `decision` | `migrate`, `reauthorize` or `exclude` |
| `reason` | mandatory for `exclude` and for any decision different from the class default |
| `target` | Kumoren object id after import (filled by the tool) |
| `confirmed_by` | IdP subject of the owner who confirmed the row, and time |
| `outbound` | `true` if the object can cause an external effect (post, call, file write outside the old hub) |

`kumoren migrate inventory validate` refuses an inventory that has rows without a decision, rows
with `outbound: true` and no freeze action, owners not found in the IdP, or a team object
decided `migrate` straight into a governed bank. The pilot lead approves the inventory after every
owner confirmed their rows; the approval is a `pilot.decision` event with the inventory digest.

### 15.3.3 What is never migrated

- Secrets of any kind: tokens, keys, passwords, cookies. Each is re-authorized by its owner and the
  old one is revoked at the upstream after the point of no return.
- Executable configuration, plugins, hooks, startup scripts and local caches including `state.db`.
  Only Kumoren Engine runs. At wake the hub renders trusted read-only `config.yaml` under
  `KUMOREN_HOME=/home/agent/.kumoren`; never restore engine code or configuration from an export
  ([chapter 6](06-hermes-lifecycle.md#64-volumes)).
- Symbolic links, device files and paths outside the workspace; they are reported, not imported.
- Any item whose source rights cannot be established. Deny unknown access even for the owner;
  record the exclusion without exposing content
  ([chapter 8](08-memory-and-knowledge.md#84-acl-model-and-derived-data-closes-b04)).
- Approvals and permissions granted in the old hub. Approval scopes start empty in Kumoren; an
  `always` grant must be created again as a managed grant with a second person
  ([chapter 5](05-identity-and-security.md#510-managed-grants-always)).

## 15.4 Migration mechanics

Import runs through the public admin API with a migration service principal whose rights are
limited to the pilot team and which is disabled after the pilot exit. Every imported object
carries provenance `import:<old-hub-id>@<checksum>` and appears in the audit.

1. **Principals** are not imported. The tool waits until each pilot member has signed in once
   (journey of [chapter 2](02-roles-and-journeys.md#24-the-first-result)) and then binds rows to
   the principal by IdP subject.
2. **Agents and archives.** For each agent the tool builds a `home` and a `work` archive from the
   export, validates them with the same rules as a restore (no links, no configuration, no paths
   outside the root), streams both to the hub, which verifies digests and commits generation 1 with
   `reason: import`. The head pointer moves only after both digests are verified. On wake the
   trusted hub rechecks ACLs and signs a filtered view bound to that manifest, generation and
   exclusions. No original archive or direct storage handle goes to the pod
   ([chapter 6](06-hermes-lifecycle.md#66-snapshots-two-archives-one-manifest-generations-closes-b08)).
3. **Personal memory** is retained into `u:<person>` with ACL tag `owner:<person>` and provenance;
   items whose source is a team document get that team's tag as well, so they disappear from recall
   if the person leaves the team.
4. **Team knowledge** becomes proposals in the steward queue of the pilot team. The steward
   publishes the accepted ones; nothing is written to `t:` by the tool.
5. **Schedules and bindings** are created in state `disabled` with `import` provenance.
6. **Skills** are non-executable data only, published as registry versions in label `candidate`; the eval gate runs; only
   passing versions get `default`.
7. **Re-authorization.** Each owner sees a "reconnect" list on the home screen (mockup 17) with the
   tools their old agents used; the cutover checklist counts the remaining reconnects.

Import is idempotent: rerunning it with the same inventory digest changes nothing; a row whose
checksum changed is re-imported as a new generation (agents) or a new version (proposals, skills).

## 15.5 Rehearsal on a copy

The rehearsal proves the migration on a copy of the old hub's data in an isolated Kumoren
namespace (`kumoren-rehearsal`) where nothing can leave.

| Step | Action | Pass criterion |
|---|---|---|
| R1 | Old-hub maintainer takes a consistent read-only copy of the old hub's stores; records the copy time `C` | copy checksums recorded |
| R2 | Install Kumoren in the rehearsal namespace with all outbound adapters in `record` mode: Mattermost, MCP write tools, e-mail; model endpoint = model double ([chapter 14](14-performance-and-quality.md#141-building-blocks-and-provenance)) | postflight shows `record` mode for every adapter |
| R3 | Import the inventory | every `migrate` row has a `target`; every `exclude` row has a reason |
| R4 | Reconcile counts and checksums per class (15.6.4) | zero differences |
| R5 | Replay one week of recorded Mattermost events from the old hub's channels through the inbound path, each event twice and in shuffled order | each post accepted once (dedup by post id); no outbound post leaves; the `record` table shows the answers that would have been posted |
| R6 | Enable imported schedules in a test clock covering at least one weekly and one hourly occurrence across a DST transition | each expected occurrence fires exactly once at the right local time; no extra or missed occurrence; background start checks run against the test IdP |
| R7 | Each pilot member signs in to the rehearsal stand, opens their agent, finds their files and memory | every member confirms; findings logged |
| R8 | Rehearse the rollback of 15.7.3 | old hub reactivation steps run on the copy; timing recorded |
| R9 | Check egress | counters to Mattermost, MCP upstreams and any host outside the allow list are zero |
| R10 | Exercise the §15.7.1 stop for each kind separately with test clocks and a local recording receiver (§15.11) | proof of the fence before G3, including restart and restore; no live send |

At least two rehearsals are run; the last one no more than 7 days before cutover and with the same
release and inventory tool version that will be used at cutover. The rehearsal measures the time of
each step; the freeze window of 15.6 is set to the measured time of delta + reconcile + sender
switch, plus 100 %. A rehearsal with any failed step is repeated after the fix.

## 15.6 Cutover

![Pilot cutover](diagrams/pilot-cutover.png)

The diagram shows the sequence: inventory → rehearsal → freeze → delta → single sender, with the
rollback path back to the old hub from every step until the point of no return.

### 15.6.1 States

| State | Entered when | Next | Rollback possible |
|---|---|---|---|
| `planned` | inventory approved | `rehearsed` | — |
| `rehearsed` | last rehearsal passed | `frozen` | — |
| `frozen` | old hub triggers frozen (15.6.2) | `delta_loaded` or `rolled_back` | yes, by fenced abort below |
| `delta_loaded` | delta imported (15.6.3) | `reconciled` or `rolled_back` | yes |
| `reconciled` | reconciliation clean (15.6.4) | `single_sender` or `rolled_back` | yes |
| `single_sender` | Kumoren sending switched on (15.6.5) | `live` or `rolled_back` | yes (15.7.3) |
| `live` | first day of pilot traffic passed the day-one checks | `stabilized` or `rolled_back` | yes, until the point of no return |
| `stabilized` | all §15.7.4 conditions met | final | no; the old hub is decommissioned |
| `rolled_back` | rollback completed | `planned` (after the cause is fixed) | — |

The state lives in the hub (`GET /api/v1/admin/pilot-cutover`) and every transition is an audit
event with the decider.

**Abort before ownership transfer.** On timeout, incomplete drain, bad C digest or missing
receipt, stop promotion. Fence Kumoren and prove no new claim escaped. Invalidate staged intents,
retain audit and quarantine, and use §15.7.3 to restore exclusive old ownership and catch up
freeze events by ID before declaring `rolled_back`. Without proof stay stopped with both sides
fenced. Inject abort after baseline and after delta, including a late old ACK. Never reset a
fence simply because the window elapsed.

### 15.6.2 Freeze

At the freeze time `F`, announced at least 3 working days before:

1. Old-hub maintainer disables all schedules of the old hub and records the list.
2. Old-hub maintainer stops the old hub's ingestion of Mattermost events (WebSocket client,
   outgoing webhooks, slash commands).
3. Mattermost admin **deactivates** (does not delete) the old hub's bot account and disables its
   integrations; the list of deactivated items is kept for rollback.
   Fence **every** outbound inventory row at its upstream or credential boundary, including
   scripts, webhooks and retry workers. Record drain receipts and independent receiver logs
   through S. A surviving script, unknown in-flight effect or missing proof blocks the switch.
4. Running jobs of the old hub are allowed to finish up to the freeze window; any still running
   are cancelled and listed with their owners.
5. Pending approvals in the old hub expire; their owners are told to re-request them in Kumoren.
6. The old hub becomes read-only; its stores are not changed until the point of no return.

Members can read Mattermost during the freeze; an informational post in each bound channel says that
agent answers resume after cutover. Messages posted to the agents during the freeze are not lost:
they are handled after cutover by the catch-up of 15.6.5.

### 15.6.3 Delta

Before applying changes, import the immutable baseline C into **production** under the same
fences, using §15.4 with production identities, no rehearsal tokens, queued sends or approvals.
Verify source IDs, tombstones, ACLs and checksums against the signed inventory. Resume by
source ID and version; missing unchanged rows or duplicate imports fail reconciliation.
Include this preparation in window sizing unless staged and reverified before freeze.

The delta is every change in the old hub between the last rehearsal copy time `C` and the final quiescent snapshot `S` after the drain. Fence old writes through switch. The
export adapter produces a delta inventory: new, changed and deleted rows with checksums. The tool
imports new and changed rows as in 15.4 (new generations, new proposal versions) and applies
deletions as forget or delete in Kumoren. Rows whose owner decision is missing block the delta; the
pilot lead decides them or excludes them.

### 15.6.4 Reconcile control data

The tool compares the old hub at `S` with Kumoren after the delta:

| Check | Pass |
|---|---|
| Counts per class and decision | equal for `migrate` rows; `exclude` rows have reasons |
| Checksums per migrated object | equal to the export at `S` |
| Archives | both digests of every imported generation verified; head pointer at the import generation |
| Schedules | same cron, time zone, owner and target; all still `disabled` |
| Bindings | every Mattermost channel the old hub served has a disabled binding or an exclusion |
| Outbound actions after old sender fence | zero (per inventory row, from both sender and receiver evidence) |
| Re-authorization | remaining reconnects listed per owner; tools without reconnect stay unavailable, not borrowed |
| Rights | compare effective readers on **every** migrated object against its original audience and current source ACLs; require a subset of both. Exclude a proposal if its steward lacks either right; test a two-reader document with an outside steward. Missing mappings or incomplete evidence block access and cutover. The security contact also samples 10 objects |

Any difference stops the cutover in state `delta_loaded` until fixed or until the pilot lead
decides to roll back.

### 15.6.5 Exactly one sender and event dedup

1. Start inbound with sends locked. `F` is a wall-clock announcement, not ownership. At step 2
   of freeze persist per-channel last acknowledged source cursor, complete accepted-ID ledger
   and pending outcomes; drain and reconcile in-flight work through deactivation. Replay with
   overlap from the last proven complete prefix through a confirmed high-water mark, then join
   live events by channel and post ID. Without reliable cursors require exhaustive ID inventory
   and gap reconciliation; never sort random IDs to infer ownership. Missing evidence blocks switch.
   Persist one decision per ID: old-owned (never send), new eligible (one outbox intent after live
   authorization), denied, or uncertain (quarantine until reconciled). Recheck before dispatch.
   Preserve both ledgers and uncertain claims on rollback. No transport exactly-once assumption.
2. Every inbound post is accepted once by its Mattermost post id (the `channel_events` unique key);
   catch-up, WebSocket replays and double deliveries are dropped.
3. The operator verifies that the old bot is deactivated (Mattermost API reports `delete_at` set)
   and that no old-hub process holds a connection.
4. Only after local G3 and §15.7.1 pass may the operator enable runtime `sendEnabled`.
   The §12 chart value only seeds record mode; runtime changes require an audited admin action. While off, the adapter
   stays in `record` mode, retaining outbox entries, not authorizing a backlog replay. Enabling
   this flag cannot lift a stop or substitute for current dispatch authority.
5. Postflight `PO-MM-01` posts a probe with an operation key and the reconciliation probe finds it
   exactly once.
6. Bindings and schedules are enabled by their owners; each schedule passes the background start
   check before its first run.

There is no moment with two senders: the old bot is deactivated before the new sender starts, and
the new sender is off whenever the old one could be on. A duplicate is therefore a defect, not a
race, and is a stop criterion.

### 15.6.6 Day-one checks

Within the first working day: every pilot member reaches a first result
([chapter 2](02-roles-and-journeys.md#24-the-first-result)) without help, except members whose
"no group" denial is correct; no outbox `needs_review` or operation `needs_human` remains; no duplicate post is reported;
alerts of [chapter 14](14-performance-and-quality.md#147-alert-rules) are quiet or explained. Passing
moves the state to `live`.

## 15.7 Stop and rollback

### 15.7.1 Criteria

| Trigger | Examples | Kind |
|---|---|---|
| Duplicate external action | the same message posted twice; a tool mutation executed twice; a schedule fired twice | hard: stop |
| State loss | an inventory object missing or with a different checksum; lost files; lost schedule; lost team knowledge | hard: stop |
| Rights violation | a user sees another user's private data, `ta:` state or memory; an action ran without a required approval; a revoked person's agent acted | hard: stop, security contact informed within 1 h |
| Unknown outcome not reconciled | any pilot outbox entry in `needs_review` or operation in `needs_human` aged **≥ 4 h**, or age or coverage unknown | hard: automatically stop all pilot sends |
| SLO breach | wake p95, availability or approval delivery outside the objectives of [chapter 14](14-performance-and-quality.md#146-service-level-objectives) for one working day | soft: pilot lead decides |
| Member blocked | a member cannot do daily work for half a day and no workaround exists | soft: pilot lead decides |

**Pilot send gate (authoritative rule).** Track each unresolved episode from its first durable
entry into the relevant state using trusted server time. Keep the original timestamp through
updates, retries, handoff, restart and PITR. Do not infer age from `updated_at`, job creation or
restore time. The two state machines remain separate. Check every pilot record, not only runnable
jobs, the current sender or linked pairs. A missing timestamp, unreliable clock, failed read or
incomplete recovery evidence is a stop, not an empty result.

Arm a durable stop at the earliest deadline. Re-evaluate on state changes, on startup **before**
queues, schedules or senders resume, and at the final dispatch boundary of every attempt,
including retries, jobs, channels and tools. Serialize decisions with the stop fence; invalidate
unclaimed dispatch authority and reject stale workers even if a timer or alert is delayed.
Count committed claims as in flight even before the first byte (§4.14); strict stop at effect
requires a receiver fence. Without proof of drain or fencing, never activate the other sender.
Reconcile accepted attempts without replay. Persist the stop, page the operator and
show kind, reference, original time or missing evidence and reason to authorized responders only.
The [24 h ticket](14-performance-and-quality.md#147-alert-rules) is independent of enforcement.

### 15.7.2 Stop

On a hard trigger, fence new external effects across all pilot adapters immediately. The operator
confirms the automatic stop or invokes it directly, without waiting for a decision:

1. Switch runtime `sendEnabled` off (adapter to `record` mode) and pause the `outbox`,
   `schedules` and `continuations` Oban queues. Fence in-flight dispatches and reconcile uncertain sends;
   pausing a queue does not cancel a running worker.
2. Post a notice in the pilot channel from a human account.
3. Report the trigger, evidence and time to the pilot lead.

Within 1 hour of the report (hard triggers) or by the next working day (soft triggers) the pilot
lead decides: **fix forward** or **roll back**. Resume only by audited decision after resolving
all stop causes, proving evidence complete and rechecking the gate and single sender. A restart,
alert acknowledgement, configuration change or successful probe cannot clear the latch.
Reserve rollback for causes that cannot be fixed within one working day.

### 15.7.3 Rollback

1. **Stop the new system**: sending off, inbound off, queues paused, agent pods allowed to sleep
   and save. Kumoren stays installed for analysis.
2. **Reconcile performed actions**: inventory every intent and **all** attempts since `F`, including
   posts, tool mutations and job submissions. Match keys, owners, outcomes and effects against
   independent durable evidence through the last possible send (§13); a restored operation table
   or outbox alone cannot prove completeness. Include attempts absent from the restored database.
   If the tail, any retry or a stop decision cannot be accounted for, keep **both** senders fenced
   and queues closed; escalate instead of entering step 3. Never reconstruct a missing send by
   replay. Use only currently authorized, read-only reconciliation (§4.14); without that authority
   keep the item blocked. Never resend on rollback. Hand unresolved keys to the lead and owners as
   blocked, not as old-hub work. Do not return a sender while the pilot stop applies or if it cannot
   exclude those keys and their triggers.
   Even before rollback, a retry after consumed `once` requires fresh approval, including a
   pre-send leader change. Reauthorize live session or managed grants, recheck rights and exact
   binding, and never retry an unsafe unknown. Count permitted attempts separately from effects.
3. **Return the previous consumer**: while fenced, import handled IDs and quarantines into
   the old durable dedup store or an enforcing ingress filter covering every ingestion path.
   Prove restart and duplicate delivery cannot bypass it; otherwise prohibit rollback activation.
   Only after the following handoff may the admin reactivate the listed integrations and the
   maintainer restore writes, ingestion and schedules in order. Transfer by immutable ID, not
   time. Replay overlapping history from the last proven complete prefix through a confirmed
   high-water mark, join live buffering and deduplicate durably. Exclude proven handled IDs,
   quarantine uncertain IDs, assign all unhandled IDs exclusively to the old hub. Without
   complete evidence stay fenced. Test late arrival, lost ACK, tied times and unprocessed
   events before and at handoff: exactly one owner or explicit quarantine per ID.
4. **Return user work**: files, memory and notes created in Kumoren after `F` are exported per
   owner (`GET /api/v1/me/export`) under current source ACLs and handed over; they are not merged into the old hub
   automatically.
5. **Record**: a `pilot.rolled_back` event with the cause, the action list and the decider; a
   written analysis before the next attempt, which restarts at `planned` with a new rehearsal.

Again exactly one sender: step 1 completes before step 3 starts. The rollback was rehearsed in R8;
its measured time is published to the pilot team before cutover.

### 15.7.4 Point of no return

The old hub is kept intact and restorable for at least 30 days after `live`. Enter `stabilized` and decommission only after this minimum,
when the pilot exit criteria of 15.8 (wave 0) hold and the pilot lead signs. After that, old
credentials are revoked at their upstreams and the migration service principal is disabled.

## 15.8 Waves to 1,000 employees

### 15.8.1 Waves

| Wave | Users | Stand | Purpose |
|---|---:|---|---|
| 0 — pilot | about 10 (the pilot team) | minimal stand ([chapter 12](12-installation.md#1231-minimal-stand-pilot-up-to-about-100-users)) | replace the old hub; first measurements |
| 1 — early teams | about 50 (3–5 teams of different kinds: engineering, analytics, a business function) | minimal stand | team agents, stewards, delegation and the board in other teams |
| 2 — departments | about 200 | HA stand ([chapter 12](12-installation.md#1232-ha-stand-production-about-1000-users)) | first production scale; HA and failover in real use |
| 3 — half | about 500 | HA stand, agent pool sized from wave 2 measurements | morning burst at scale; second-active-hub decision (`TP-SC-09`) |
| 4 — all | about 1,000 | HA stand | the company profile |

### 15.8.2 Entry criteria (every wave)

1. The exit criteria of the previous wave hold.
2. The capacity report ([chapter 14](14-performance-and-quality.md#1410-measurement-and-reporting))
   is recomputed with measured values from the previous wave and the target user count (use
   documented assumptions before wave 0). Require current CNI evidence, disk headroom and nodes
   in place; no procurement or expansion from the planning estimate alone.
3. IdP groups for the new teams exist and map to Kumoren teams; each new team has a team admin and a
   steward.
4. Model endpoints and budgets for the new teams are set; no team starts without an allowed model
   list and a budget.
5. A restore drill passed within the last `backup.drill.schedule`.
6. Support for the wave is staffed: a named contact per new team and an announced channel.
7. For wave 2: the HA stand is installed, the HA tests of [chapter 14](14-performance-and-quality.md#149-test-plan-from-review-3)
   (`TP-SC-03`…`08`) passed, and the data of waves 0–1 are moved to it by backup and restore, with a
   drill-style verification before traffic.

### 15.8.3 Exit criteria (every wave)

| Criterion | Threshold |
|---|---|
| Duration | at least 2 weeks of normal work (wave 0: 4 weeks) |
| SLOs | all SLOs of [chapter 14](14-performance-and-quality.md#146-service-level-objectives) met over the last 2 weeks |
| External action correctness | zero duplicated or lost external actions; complete evidence, no active stop; neither outbox `needs_review` nor operation `needs_human` aged ≥ 24 h; the earlier pilot gate (§15.7.1) must also pass |
| Rights | zero confirmed rights violations |
| First result | ≥ 90 % of new users reached a first result on day one without help |
| Incidents | no open incident of severity `page`; every incident has a written analysis |
| Cost | node-hours and model cost within ±20 % of the forecast of the entry capacity report |
| Measurements | `TP-SC-01` measurements of the wave recorded; assumptions replaced |
| Sign-off | wave 0: pilot lead; waves 1–4: the platform owner, after asking each team admin of the wave |

A wave that fails an exit criterion is not followed by the next wave; it continues until the
criterion holds, or the cause is fixed and the wave is restarted. Rolling a wave back means removing
the wave's users from the IdP groups mapped to Kumoren (their agents sleep and their data stay for
export); it never affects earlier waves.

### 15.8.4 Migration of other self-built tools

Other teams may also run their own agent tools. For wave 1 and later, a team that replaces a tool
follows the same procedure as the pilot (inventory, rehearsal, freeze, delta, single sender,
rollback) with that team's lead as decision owner; a team without such a tool simply starts.

## 15.9 Communication

| When | What | To |
|---|---|---|
| Inventory start | what moves, what is excluded and why, what each person must confirm | pilot team |
| 3 days before freeze | freeze time, expected window, what works during the freeze, how to report | pilot team, bound channels |
| Freeze, cutover, live | short status posts from a human account | pilot channel |
| Stop or rollback | what happened, what is affected, next update time | pilot team, security contact if rights are involved |
| Wave start | sign-in guide, model choice, approvals, how to reach support | users of the wave |

## 15.10 Failure modes

| Failure | Detection | Response |
|---|---|---|
| Old hub posts after freeze | Mattermost shows posts by the old bot after deactivation | stop; check deactivation; reconcile those posts |
| New adapter answers pre-cutover posts | posts answered with a trigger already owned by the old sender | stop; fix the catch-up cursor; quarantine uncertain sends and reconcile under §15.7.1 |
| Import of an archive with configuration or links | validation error in the import | the row is not imported; the owner chooses files to keep |
| Owner unavailable to confirm rows | inventory validation lists unconfirmed rows | pilot lead decides or excludes |
| Reconnect not done | remaining reconnect list | tool unavailable for that person; never borrowed from another person |
| Rollback slower than rehearsed | timing | stop state remains (no sender), so no harm accumulates while rollback completes |

## 15.11 Acceptance

1. The inventory validation refuses a row without decision, a row without owner marked `migrate`,
   an `outbound: true` row without a freeze action and a team row targeting `t:` directly.
2. In the rehearsal, egress counters to Mattermost, MCP upstreams and non-allow-listed hosts are
   zero; the `record` table holds the would-be posts.
3. Replaying a week of Mattermost events twice in shuffled order produces each answer once in the
   `record` table.
4. Importing an archive with a symbolic link or a configuration file imports nothing for that row
   and reports why.
5. No secret value from the old hub appears in the Kumoren database, vault import log or object
   store (scan of the rehearsal stand).
6. During cutover there is no interval in which both the old bot and the Kumoren adapter can post:
   the audit shows `sendEnabled` turned on after the old bot's deactivation time.
7. Replay overlapping pages with two posts exactly at `F`, one old-owned and one new; revoke a
   third during freeze, lose an ACK and roll back. Only the eligible new post may send; no repeat
   of old or uncertain effects. A gap blocks cutover.
8. A forced duplicate in a test (the same outbox job run twice) is caught by the reconciliation
   probe and only one post exists; the stop procedure is triggered by `KumorenOutboundKeyCollision`.
9. The rollback rehearsal reactivates the old hub on the copy, the performed-action list is
   complete, and no action is repeated. Include a lost reply and a leader change after authorization;
   verify the old sender receives neither a replay instruction nor a reusable approval.
10. Every cutover transition, stop and rollback is audited with the actual actor (including an
    automatic fence); `pilot.decision` names the lead or written delegate for the disposition.
11. Each wave has a recorded entry and exit check against 15.8.2 and 15.8.3.
12. For R10 inject only one `needs_review` entry, then separately only one `needs_human` operation.
    Just before 4 h an unrelated authorized synthetic send is possible; at exactly 4 h and after,
    no new dispatch claim commits, even with a preclaimed job, paused alerting or a retry.
    Delay an earlier committed claim past the deadline: classify as in flight and require
    reconciliation or receiver fencing before handoff; do not infer zero late arrivals.
    Restart and restore across the boundary: verify original age, visible reason and zero dispatch
    before queue unlock. Repeat with unknown age, PITR before intent and a missing later attempt:
    neither sender resumes. At 24 h verify the separate ticket for each kind. Restore complete
    evidence and resolve the incident; only the audited restart may permit fresh authorized work.

## 15.12 Decision records

- [ADR-0033](../adr/0033-pilot-cutover-and-rollback.md) — pilot cutover and rollback (created
  here; closes review B13).
- [ADR-0031](../adr/0031-capacity-sizing.md) — capacity recomputed before each wave.
- [ADR-0022](../adr/0022-background-start-check-and-revocation.md) — schedules re-enabled only through
  the background start check.
- [ADR-0024](../adr/0024-private-team-agent-state-single-steward.md) — team knowledge only through
  the steward.
- [ADR-0026](../adr/0026-hub-leadership-sessions-epoch.md) — operation keys and reconciliation.
- [ADR-0028](../adr/0028-workspace-snapshots-two-archives.md) — import as generation 1.
- [ADR-0029](../adr/0029-backup-and-restore-topology.md) — move to the HA stand by backup and restore.
- [ADR-0034](../adr/0034-approval-card-and-scopes.md) — approvals are not migrated.
