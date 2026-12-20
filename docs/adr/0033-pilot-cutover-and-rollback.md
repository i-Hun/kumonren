# ADR-0033: Pilot cutover and rollback

> Post-probe amendment to `5d6d9df`: §15 owns the stop fence for both senders. A missing history is not an empty queue.

Status: accepted (20 December 2026).

Closes review **B13**: the pilot replaces the pilot team's existing self-built agent hub through an
inventory, migration with re-authorization and explicit exclusions, a rehearsal on a copy without
outbound actions, a frozen cutover with delta transfer and reconciliation, exactly one sender to
the messenger, deduplication of messenger events, and stop and rollback criteria with the pilot lead
as decision owner. Specification: [15-pilot-and-rollout.md](../spec/15-pilot-and-rollout.md).

## Context

The pilot team (about 10 people) already runs its own agent hub connected to Mattermost. The earlier
plan started Kumoren next to it. The review found that this risks:

- two bots answering the same message, and scheduled jobs running in both systems;
- state lost or silently changed in transfer (memory, files, schedules, team notes);
- rights widened in transfer: copied tokens, approvals carried over, team knowledge written without
  the steward;
- no defined way back: after a bad day nobody would know which actions Kumoren had already
  performed, so the old hub could repeat them;
- no single person to decide stop or rollback.

[ADR-0026](0026-hub-leadership-sessions-epoch.md) gives operation keys and reconciliation of
unknown outcomes; [ADR-0028](0028-workspace-snapshots-two-archives.md) gives verified archive
generations; [ADR-0024](0024-private-team-agent-state-single-steward.md) keeps team knowledge behind
one steward; [ADR-0034](0034-approval-card-and-scopes.md) defines approval scopes.

## Decision

1. **Inventory first.** Every object of the old hub with an owner, state or external effect is
   listed with owner, checksum and one decision: migrate, re-authorize or exclude. Owners confirm
   their rows; the pilot lead approves the inventory. Nothing moves that is not listed.
2. **Migrate data, never rights.** Secrets, approvals, executable configuration, plugins and hooks
   are not copied. Integrations are re-authorized by their owners. Team knowledge becomes steward
   proposals. Schedules and channel bindings are created disabled.
3. **Rehearse on a copy.** At least two rehearsals in an isolated namespace with every outbound
   adapter in `record` mode and a model double; a week of messenger events is replayed twice in
   shuffled order; egress to the messenger and tool upstreams must be zero. The rollback is
   rehearsed too. The freeze window is the measured time plus 100 %.
4. **Freeze, delta, reconcile.** At the announced freeze time the old hub's schedules and ingestion
   stop. Fence all inventory senders, verify baseline C in production and apply C→S only
   after drain (§15.6); reconcile unchanged rows too.
   Transfer the effect ledger and pending receipts. In either direction fence claims, stop and
   drain all old workers, revoke send credentials and prove no old attempt can still commit
   (receiver fencing or confirmed drain). Quarantine unknown receipts without replay; any
   difference or missing proof stops the switch. Test a paused sender just before network I/O.
5. **Exactly one sender.** Kumoren's adapter posts only after the operator has verified the old
   bot's deactivation and switched the audited `sendEnabled` flag on; before that it runs in `record`
   mode. Assign by durable event ownership under §15.6.5, not the announcement time;
   eligible posts during the freeze get one logical response after cutover, not a guarantee of external exactly-once delivery.
6. **Stop at once, decide within the hour.** Duplicate external actions, state loss, rights
   violations and the unresolved episodes defined by §15.7 (≥4 h or unknown age/coverage,
   independent of the ≥24 h ticket) are hard triggers: the operator stops sending and
   pauses the outbox, schedule and continuation queues immediately. The **pilot lead** decides fix
   forward or rollback, within 1 hour for hard triggers and by the next working day for soft ones.
7. **Rollback in a fixed order.** Stop the new system; list every external action it performed with
   operation keys and reconcile unknown outcomes; only then reactivate the old bot and hub; hand
   users' new work back as exports. The old hub stays restorable for at least 30 days after go-live
   and is decommissioned only after the pilot exit criteria hold and the pilot lead signs.
8. **Waves after the pilot.** Expansion to about 1,000 employees runs in waves (about 50, 200, 500,
   1,000) with written entry and exit criteria; each wave starts only after the previous one exits
   and the capacity report ([ADR-0031](0031-capacity-sizing.md)) is recomputed.

## Rejected alternatives

- **Run both hubs in parallel for a while.** Two senders by construction; duplicates become a race
  instead of a defect.
- **Big-bang import without a rehearsal.** The first test of the import would be on live data with
  live outbound actions.
- **Copy tokens and approvals to save users' time.** Widens rights silently and keeps secrets whose
  holders cannot be audited; re-authorization takes minutes per person.
- **Write team notes straight into the team bank.** Bypasses the single steward (B03).
- **Delete the old bot at cutover.** Makes rollback depend on recreating integrations under time
  pressure; deactivation is reversible.
- **Let the operator decide rollback.** The operator stops; the outcome belongs to the team that
  bears it, so the pilot lead decides.

## Consequences

- An export adapter for the old hub has to be written; it is read-only and not part of the
  Kumoren release.
- The Mattermost adapter needs a `record` mode, an audited `sendEnabled` flag and a catch-up cursor
  bound to a proven complete prefix. Require reverse dedup enforcement before rollback (§15.7.3).
- Pilot members spend time on confirming inventory rows and reconnecting tools before cutover.
- The old hub's infrastructure is kept for at least 30 days after go-live.
- Every cutover transition, stop and rollback becomes an audit event naming the decider.

## Verification

- Inventory validation refuses rows without decision or owner, outbound rows without a freeze
  action, and team rows targeting the team bank directly.
- Rehearsal egress counters to the messenger, tool upstreams and non-allow-listed hosts are zero.
- Double replay of a week of events yields each answer once in the `record` table.
- The audit shows `sendEnabled` switched on after the old bot's deactivation time.
- A forced duplicate outbox run produces one post and triggers the stop procedure.
- The rehearsed rollback reactivates the old hub on the copy with a complete performed-action list
  and no repeated action.
- These checks are `AT-B13` in the acceptance matrix of
  [chapter 16](../spec/16-acceptance-and-release.md#167-end-to-end-acceptance-matrix-b01b15).
