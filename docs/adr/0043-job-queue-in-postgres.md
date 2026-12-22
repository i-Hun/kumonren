# ADR-0043: The job queue: Oban behind our own interface

Status: proposed, the owner chooses. Closes the queue check of the [roadmap](../ROADMAP.md).

## Context
A change and its job must be stored together or not at all. ADR-0040 ruled Oban out because it is written in Elixir. The owner never meant that ban ([ADR-0044](0044-gleam-core-elixir-packages.md)), so the choice is about cost and risk only.

## The trial
Both went through the same failures on a real PostgreSQL. Our table is the code of this pull request, and its tests run in CI. Oban 2.24.3 was tried in a separate project that is not kept.

| Question | Our table | Oban |
|---|---|---|
| A job in the same transaction as our `pog` writes | Yes | Yes. Oban documents adding a job with plain SQL, so Ecto stays out of our transactions |
| Process dies in the middle | Nothing is left | Nothing is left |
| 20 equal jobs at the same time | One is added | One is added, through a unique index of ours |
| Crash, hang, refusal of a job | Retried or closed | Retried or closed |
| Node killed during a job | Free when its own lease ends | Free after one common time, which must be longer than the longest job |
| Late write of the old worker | Refused | Refused, by its code; not tried |
| Schedules, cleanup, history of errors, several workers | To be written | Ready; schedules and cleanup not tried |
| View of failed jobs | To be written | A table to query; the ready web page needs Phoenix |
| Code of ours | 590 lines of Gleam, 66 of SQL | About 65 lines of Elixir, 50 of Gleam, and its tables as a migration |
| Other cost | None | A second connection pool, eight more packages, Elixir in the build |
| Maturity | New | 31 million downloads, released this month |

## Decision
- Take Oban for running jobs. Retries, cleanup and schedules are where queues usually go wrong, and [ADR-0004](0004-state-in-postgres.md) already counts on schedules.
- `pog` and `squirrel` stay for our own tables. Ecto is used by Oban alone.
- The public functions of `packages/jobs` stay as they are: `enqueue` in the caller's transaction and `worker` with a typed outcome. Only the inside changes, and the tests of this pull request become its acceptance.
- The time limit of a job is set for its queue. Orphans are freed a little after the longest limit.

## Alternatives
- **Our own table.** It works and is easy to read. It is the better choice if jobs stay few and never need schedules. Its price is that every later feature and every rare failure is ours.
- **`grind` or `m25`.** Written in Gleam, but young: 3,700 and 1,000 downloads.
- **Ecto for everything.** One pool, but `squirrel` and its types would go.

## Found on the way
- `pog` 4.1.0 reports a lost connection inside a transaction as *unavailable*, but in about one of ten cases it crashes the calling process, because its `convert_error` has no case for `einval`. Nothing is stored wrongly. The caller of the hub sees 500 instead of 503.
- A transaction that never ends is cut after five seconds.
- The worker module of a bridge must be loaded before Oban starts, or its jobs fail as *unknown worker*.
