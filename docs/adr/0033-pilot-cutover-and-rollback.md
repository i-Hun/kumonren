# ADR-0033: Pilot cutover and rollback

Status: accepted 2026-12-20. Closes review B13.

## Context
Running beside the pilot team's own hub risks duplicate answers, lost state and widened rights.

## Decision
- Inventory every object with owner and decision; migrate data, never rights.
- Rehearse twice on an isolated copy with zero egress.
- Freeze, fence senders, transfer delta, reconcile; exactly one sender (`sendEnabled`).
- Hard triggers stop sending; the pilot lead decides within 1 hour.
- Old hub stays restorable ≥ 30 days; waves follow [ADR-0031](0031-capacity-sizing.md).
- Rules: [§15](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/15-pilot-and-rollout.md).

## Consequences
- Checks: `AT-B13`.
