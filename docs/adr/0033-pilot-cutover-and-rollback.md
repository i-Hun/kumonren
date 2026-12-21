# ADR-0033: Pilot cutover and rollback

Status: accepted (20 December 2026). Closes review B13. Post-probe amendment to `5d6d9df`.

## Context
Running Kumoren beside the pilot team's own hub risks duplicate answers, lost state and widened rights.

## Decision
- Inventory every object with owner and decision; migrate data, never rights.
- Rehearse twice on an isolated copy with zero egress.
- Freeze, fence senders, transfer delta, reconcile; exactly one sender (`sendEnabled`).
- Hard triggers stop sending; the pilot lead decides within 1 hour.
- The old hub stays restorable ≥ 30 days; waves follow [ADR-0031](0031-capacity-sizing.md).
- Rules: [chapter 15](../spec/15-pilot-and-rollout.md).

## Consequences
- Checks are `AT-B13`.
