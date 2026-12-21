# 15. Pilot and rollout

Pilot cutover and waves ([ADR-0033](../adr/0033-pilot-cutover-and-rollback.md)).

## 15.1 Building blocks and provenance

[§3.2](03-components.md#32-full-provenance-table); old-hub exporter is read-only.

## 15.2 Roles and decision rights

Pilot lead owns every decision (inventory, date, resume, rollback, exit), audited as `pilot.decision`. Operator may switch to `record` mode at once.

## 15.3 Inventory

- Needs local G2 (§16.2). Every object with owner, state or external effect is decided `migrate`, `reauthorize` or `exclude`.
- Rows carry `id`, `owner`, SHA-256 `checksum`, `provenance`, `decision`, `reason`, `outbound`, `confirmed_by` (owner's IdP subject, time), more. No owner or unknown source access → `exclude`.
- Never migrated: secrets (owners reconnect), engine configuration, plugins, hooks, `state.db`, links, outside paths, old approvals and grants. Agents need explicit model choice.
- Transcripts excluded unless every contributor consents and source access is proven; then read-only in `/work/imported/` with intersected ACLs, never auto-retained into memory.
- Team notes become steward proposals, never direct `t:` writes. Schedules and bindings arrive disabled (bindings via `PUT /api/v1/teams/{team_id}/channel-bindings/{channel_id}`).
- In-flight: jobs finish or are cancelled before freeze; pending approvals expire at freeze; open tasks migrate to the board.
- `kumoren migrate inventory validate` refuses rows without decision, owner-less `migrate`, `outbound: true` without freeze action, team rows into `t:`.

## 15.4 Migration mechanics

Import via public admin API by a migration service principal limited to the pilot team, disabled after pilot exit; idempotent by inventory digest, provenance `import:<old-hub-id>@<checksum>`. Archives validated as restores become generation 1 with `reason: import` (head moves after both digests verify). Personal memory → `u:<person>` tagged `owner:<person>` plus source team tag. Skills enter as `candidate`.

## 15.5 Rehearsal on a copy

In `kumoren-rehearsal`, every adapter in `record` mode: R1 copy at `C`; R2 install; R3 import; R4 zero reconcile differences; R5 a week of events twice, shuffled, answered once; R6 schedules fire once across DST; R7 members confirm; R8 rollback timed; R9 zero egress; R10 each stop kind fenced. ≥ 2 rehearsals, last ≤ 7 days before cutover. Freeze window = measured × 2.

## 15.6 Cutover

- States `planned` → `rehearsed` → `frozen` → `delta_loaded` → `reconciled` → `single_sender` → `live` → `stabilized`; `frozen` until `stabilized` may go to `rolled_back`. `GET /api/v1/admin/pilot-cutover`; every transition audited with decider.
- Abort before ownership transfer (timeout, incomplete drain, bad `C` digest, missing receipt): fence Kumoren, prove no claim escaped, restore old ownership per §15.7.3; without proof stay fenced both sides; never reset a fence because the window elapsed.
- Freeze `F` announced 3 working days ahead; notice to pilot team and bound channels 3 days before freeze, human accounts post status. At `F`: old schedules, ingestion, bot, every outbound row fenced with drain receipts; old hub read-only. Mattermost admin deactivates (never deletes) old bot; operator verifies `delete_at`.
- Delta `C`→`S` imported after baseline; reconciliation needs equal counts and checksums, disabled schedules and bindings, zero outbound actions, effective readers of every migrated object ⊆ original audience and current source ACLs (test two-reader document with outside steward).
- One sender: each post ID accepted once with one persisted owner decision; uncertain IDs quarantined. Runtime `sendEnabled` enabled only after G3, §15.7.1 and old-bot deactivation. §12 chart value only seeds record mode; runtime changes need an audited admin action. `PO-MM-01` finds its probe exactly once.
- Day one: first results, no `needs_review`/`needs_human`, quiet alerts → `live`.

## 15.7 Stop and rollback

### 15.7.1 Criteria

- Hard stop: duplicate external action, state loss, rights violation (security within 1 h), or pilot `needs_review`/`needs_human` episode aged **≥ 4 h** or of unknown age.
- Soft (lead decides): a day outside a §14.6 SLO, or a member blocked half a day.
- Age counts from first durable entry on trusted server time, never `updated_at`, job creation or restore time. Missing evidence is a stop.
- Gate runs at startup before queues resume and at every dispatch; stop persists.

### 15.7.2 Stop

Turn `sendEnabled` off; pause `outbox`, `schedules`, `continuations`; fence in-flight sends. Lead decides within 1 h (hard) or next working day (soft). Only an audited decision resumes; restart, alert acknowledgement, configuration change or successful probe cannot clear the latch. Rollback only for causes not fixable within one working day.

### 15.7.3 Rollback

Fence Kumoren; reconcile every attempt since `F` against independent evidence; never resend. Old hub gets handled IDs before reactivation (late arrival, lost ACK, tied times: one owner or quarantine per ID); Kumoren work exported per owner (`GET /api/v1/me/export`). Record `pilot.rolled_back`.

### 15.7.4 Point of no return

Old hub restorable ≥ 30 days after `live`; then revoke old credentials.

## 15.8 Waves to 1,000 employees

- Waves: 0 ~10; 1 ~50; 2 ~200 on HA; 3 ~500 (`TP-SC-09`); 4 ~1,000.
- Entry: previous exit holds; capacity recomputed with measured values; IdP groups, admins, stewards, models, budgets set; recent restore drill; support staffed. Wave 2 needs `TP-SC-03`…`08`.
- Exit: ≥ 2 weeks (wave 0: 4); SLOs met; zero duplicate or lost actions; nothing aged ≥ 24 h; zero rights violations; ≥ 90 % first result; no open page incident; cost within ±20 %; `TP-SC-01` recorded; signed off.
- Failed wave blocks the next; rolling a wave back never affects earlier waves.

## 15.10 Failure modes

Old bot posts after freeze or old-owned posts answered: stop, reconcile. Missing reconnect: tool unavailable, never borrowed.

## 15.11 Acceptance

1. Validation refuses the four bad rows. 2. Rehearsal egress zero. 3. Shuffled double replay answers once. 4. Link or configuration imports nothing. 5. No old secret in Kumoren. 6. `sendEnabled` follows old-bot deactivation. 7. Two posts at `F` (old-owned, new), a third revoked during freeze, a lost ACK, rollback: only the eligible new post sends; no repeat of old or uncertain effects; a gap blocks cutover. 8. Forced duplicate trips `KumorenOutboundKeyCollision`. 9. Rollback repeats nothing, also with lost reply and leader change after authorization; old sender gets no replay instruction or reusable approval. 10. Transitions audited with actual actor; `pilot.decision` names lead or written delegate. 11. Waves record entry and exit. 12. R10 (one `needs_review`, then one `needs_human`): just before 4 h an unrelated send is possible; at and after 4 h no claim commits (preclaimed job, paused alerting, retry); an earlier claim delayed past the deadline is in flight and needs reconciliation or receiver fencing; restarts keep age; unknown age, PITR before intent or missing later attempt: neither sender resumes; 24 h tickets fire per kind; only the audited restart permits fresh work.

## 15.12 Decision records

ADR-0033, ADR-0031, ADR-0022, ADR-0024, ADR-0026, ADR-0028, ADR-0029, ADR-0034.
