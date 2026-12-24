# ADR-0043: The job queue: Oban behind our own interface

Status: accepted by the owner 2026-12-22. Closes the queue check of the [roadmap](../ROADMAP.md) and the open question of [ADR-0044](0044-gleam-core-elixir-packages.md).

## Context
A change and its job must be stored together or not at all. ADR-0040 ruled Oban out because it is written in Elixir. The owner never meant that ban, so the choice was about cost and risk only.

## The trial
Our own table and Oban 2.24.3 went through the same failures on a real PostgreSQL.

| Question | Our table | Oban |
|---|---|---|
| A job in the same transaction as our `pog` writes | Yes | Yes. Oban documents adding a job with plain SQL |
| Process or node dies in the middle | Nothing is left | Nothing is left |
| 20 equal jobs at the same time | One is added | One is added, through a unique index of ours |
| Crash, hang, refusal of a job | Retried or closed | Retried or closed |
| Node killed during a job | Free when its own lease ends | Free after one common time, which must be longer than the longest job |
| Late write of the old worker | Refused | Refused |
| Schedules, cleanup, history of errors, several workers | To be written | Ready; schedules and cleanup not tried |
| Other cost | None | A second connection pool, eight more packages, Elixir in the build |
| Maturity | New | 31 million downloads |

## Decision
- Oban OSS runs the jobs. Retries, cleanup and schedules are where queues usually go wrong, and [ADR-0004](0004-state-in-postgres.md) already counts on schedules.
- `pog` and `squirrel` stay for our own tables. Ecto is used by Oban alone.
- The tables of Oban live in the schema `jobs` of the same database. Our migration holds its version 14. Oban does not check the version when it starts, so a test compares the two: an update of Oban that needs a new migration fails in CI.
- Other packages see `enqueue` in the transaction of the caller, and a worker with a typed outcome. On 2026-12-23 the owner approved replacing the prototype API without a compatibility layer. Oban takes and closes jobs, so `postgres`, `claim` and `finish` are gone and `worker` no longer needs a store.
- One application starts one Oban with all its queues. Orphans are freed after the longest limit among them. The attempt budget starts at `attempted_at`, before the claim returns. An expired claim never enters the handler. Workers require synchronised clocks and idempotent effects: rescue is at least once, not fencing.
- A finished job holds its key. [Maintenance](0066-scheduled-maintenance.md) deletes it after 30 days, so a key is remembered that long: a queue must not be asked for an older one.

## Alternatives
- **Our own table.** It worked and was easy to read, 590 lines of Gleam. Its price is that every later feature and every rare failure is ours.
- **`grind` or `m25`.** Written in Gleam, but young: 3,700 and 1,000 downloads.
- **Ecto for everything.** One pool, but `squirrel` and its types would go.

## Found on the way
- `pog.transaction` has no savepoints. Inside another transaction its commit ends the outer one. `usage.reserve` opens a transaction of its own, so today it cannot share one with a job. The first change that needs both must give `usage` an entry for an open transaction, as `audit.record` and `sessions` have.
- `pog` 4.1.0 can raise on an unrecognised socket error or a failed rollback after disconnect. At the transaction boundary the FFI converts these driver failures to `Unavailable` (HTTP 503), not a successful write. Other exceptions propagate.
- A transaction that never ends is cut after five seconds.
- One node leads: it announces new jobs, retries and orphans. When it dies, another one leads after up to a minute, and until then jobs can wait. Nothing is lost.
- An orphan is found by the clocks of the nodes, with a reserve of one second. If they differ by more, a job can run twice, which every job must stand anyway.
- An attempt is cut by an exit signal. A job that traps exits would outlive its lease.
