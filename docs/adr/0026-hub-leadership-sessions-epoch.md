# ADR-0026: Hub leadership, sessions and epoch-checked mutations

Status: accepted 2026-12-20; amended 2026-12-21 (no longer tied to Oban and Ecto, [ADR-0044](0044-gleam-core-elixir-packages.md)) and 2026-12-23 (no automatic repeat, [ADR-0051](0051-held-call-continues-once.md)). Closes review B06.

## Context
Poolers break advisory locks, nothing fenced an old leader, blind retries duplicated effects.

## Decision
- Leadership uses a direct session (`database.directUrl`); the lock bumps the epoch.
- `NOTIFY` is a hint; sequenced rows rescanned every 30 s.
- Every mutation takes `SELECT … FOR SHARE` on the leadership row (and agent row) and checks the epoch (`stale_epoch`); a fenced leader stops taking jobs.
- External mutations need `mutations:authorize` and `opk_…` operation keys.
- An unknown outcome is never sent again automatically; another try is a new call ([ADR-0051](0051-held-call-continues-once.md)).
- Contract: [§4](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/04-planes-and-contracts.md) §4.11–4.15.

## Consequences
- Pooled installs need a direct endpoint.
