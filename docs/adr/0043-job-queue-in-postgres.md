# ADR-0043: The job queue is our own PostgreSQL table

Status: accepted when its pull request is merged. Closes the exit criterion of [ADR-0040](0040-one-repository-gleam-only.md).

## Context
ADR-0040 gave up Oban and asked for a check before anything depends on that. One transaction makes three writes and enqueues a job, and the process or the node dies in the middle. Gleam stays if typed errors, timeouts, retries and unique jobs need no Erlang of our own.

## Result of the check
The tests of `packages/storage` and `packages/jobs` run it in CI on a real PostgreSQL.

| Question | Answer |
|---|---|
| Process or node dies in the middle | Nothing is left, the pool gives a new connection |
| Unique jobs, 20 at the same time | One is added, 19 are told it is there |
| Worker dies or hangs | The lease runs out, another worker takes the job, the old one can no longer finish it |
| Transaction that never ends | Cut after five seconds, reported as *unavailable* |
| Deadlock, statement timeout, server shutdown | Reported as *unavailable* |
| Connection lost inside a transaction | Usually *unavailable*. In about one of ten cases `pog` 4.1.0 crashes the calling process, because its `convert_error` has no case for `einval` |

The last line is the only gap. It is safe: the transaction is rolled back, a job is retried and an HTTP request gets 500 instead of 503. The repair is one line in `pog`, not Erlang in this repository.

## Decision
- We stay on Gleam and `pog`.
- `packages/jobs` owns one table. A claim uses `for update skip locked` and holds the job for a lease. The number of the attempt proves the holder in every write.
- A job is delivered at least once, so its work must be safe to repeat.
- Each attempt runs in its own process with a time limit. Pauses between attempts grow from two seconds to five minutes.
- A finished job keeps its key, so a late repeat adds nothing.

## Alternatives
- **`grind` 0.4.0 or `m25` 1.0.0 from Hex.** Less code of our own, but both are young: 3,700 and 1,000 downloads. The part we need is six short queries.
- **Oban through an Elixir bridge.** Mature. The check gave no reason to pay for a second language.

## Consequences
- Schedules and a view of failed jobs are ours to add when something needs them.
- Finished jobs are not deleted yet. Add that before the pilot.
