# ADR-0026: Hub leadership, sessions and epoch-checked mutations

Status: accepted (20 December 2026). Closes review B06.

## Context
Poolers break advisory locks, nothing fenced an old leader, and blind retries duplicated effects.

## Decision
- Leadership uses a direct session (`database.directUrl`); the lock bumps the epoch.
- `NOTIFY` is a hint; sequenced rows are rescanned every 30 s.
- Every mutation takes `SELECT … FOR SHARE` on the leadership row (and the agent row) and checks the epoch (`stale_epoch`); a fenced leader pauses Oban.
- External mutations need `mutations:authorize` and `opk_…` operation keys.
- Unknown outcomes reconcile by idempotency class; at most three sends, else `needs_human`.
- Contract: [chapter 4](../spec/04-planes-and-contracts.md) §4.11–4.15.

## Consequences
- Pooled installs need a direct endpoint.
