# ADR-0027: Job/checkpoint join, hub and Oban in one database

Status: accepted (20 December 2026).

Closes review **B07**: uniqueness of `(subject, operation key)` with a request hash check; the job
record, its link to the step and the Oban enqueue in one transaction; one logical continuation per eligible checkpoint
regardless of arrival order; a sweeper for unpaired halves after a crash; a defined
outcome of the cancel versus finish race; tests for a drop after submit before the acknowledgement
and for a duplicate finish. It also fixes the database layout that B09 relies on: hub tables and
Oban tables in one PostgreSQL database, in different schemas.

## Context

An agent submits a compute job from a turn and, by default, pauses the conversation until the job
ends ([ADR-0013](0013-control-and-compute-planes.md)). The conversation then resumes with a
continuation turn that carries the job's result. This path has two halves. The **waiting** half is
a `pending_job` checkpoint written by the turn. The **result** half is the job outcome written by
the executor. The design so far showed an idempotency key in an example but did not say who joins
the two halves when they arrive in an unexpected order. The review listed the failures:

1. A fast job can finish before the turn writes its checkpoint. The outcome then has nobody
   waiting for it, and the turn later waits forever.
2. The hub can commit the submit and lose the response. The runtime retries and can create a
   second job.
3. The executor can report the finish twice (watch event and resync). The conversation can then
   resume twice.
4. A user cancels a job at the moment it finishes. Without a rule, the conversation sees either
   nothing or two results.
5. The hub can crash between writing the job and enqueuing its dispatch, or between writing the
   outcome and enqueuing the continuation. Then one half stays unpaired.

Failures 2 and 5 are about atomicity across the hub's tables and the job queue. Oban stores its
queue in PostgreSQL. Atomicity is possible here only when Oban's tables are in the **same
database** as the hub's tables, so one transaction covers both.

## Decision

1. **One database, two schemas.** The hub's tables live in schema `hub`, Oban's in schema `oban`,
   in one PostgreSQL database reached by the same transactional pool. Hindsight keeps its own
   database ([ADR-0020](0020-memory-layer.md), B09). A separate queue database or an external
   broker is not supported. The sole database bridge is Ecto SQL/Postgrex. Every coupled write
   uses parameterized domain SQL and `Oban.insert` in one `Repo.transaction` on the same Repo,
   connection and BEAM process. Roll back on either failure. A spawned task cannot join by
   sharing a pool. Oban OSS workers decode through the thin Elixir FFI (ADR-0018); bounded
   retries never bypass domain uniqueness, current authorization or epoch checks.
2. **One durable decision per join.** Adopt [§10.14](../spec/10-models-and-compute.md#1014-job--checkpoint-join-b07)
   as the sole contract for submission, executor reconciliation, outcome, settlement, suppression,
   delivery and sweeping. The database decides eligibility, not queue delivery or a watch event.
   At-least-once notifications do not imply at-least-once invocation. Inline consumption and
   suppression are alternatives to continuation, not missing halves for the sweeper to invent.
3. **Attempt identity survives queue loss.** Persist dispatch intent before external creation;
   neither name equality nor absence proves what executed. Bind evidence to immutable job spec,
   attempt generation and executor UID. Recover uncertain sends under [§4.14](../spec/04-planes-and-contracts.md#414-reconciliation-on-unknown-outcome),
   not by blind creation. All writes use [ADR-0026](0026-hub-leadership-sessions-epoch.md).

## Rejected alternatives

- **Oban in a separate database, or an external broker (Redis, NATS, Kafka).** The job row and its
  dispatch would then be written in two systems. That needs an outbox and a relay to reach the
  guarantee one transaction gives for free, and it adds a second stateful system to back up and
  restore consistently (B09).
- **Let the runtime join the halves** (poll until the job ends, then continue). The pod may sleep or
  die. The join must survive the pod, so it lives in the hub.
- **Resume on every finish event and let the runtime deduplicate.** The runtime does answer
  `already_resumed`, but this is a second line of defence. Relying on it would bill and wake twice.
- **Kubernetes `backoffLimit` for retries.** Attempts would be invisible to the hub, and the outcome
  of each attempt could not be joined or priced.
- **Advisory locks keyed by job id instead of a row lock.** That adds a second locking mechanism
  with session semantics that break behind a pooler (ADR-0026, Context 1). The row lock is
  transactional.

## Consequences

- The hub database carries the queue load. Oban's tables must be sized and vacuumed with the hub's,
  and the performance chapter measures queue throughput on the same database.
- Restore is simpler: one PITR of one database restores hub state and its queue at one consistent
  point.
- A company cannot place Oban on a different database server for isolation. If queue load ever
  requires it, this ADR must be revisited together with B09.
- Every terminal path (finish, cancel, deadline, sweeper) shares one transaction shape. A new
  terminal path must use it too, and code review checks this.
- A late real result after `expired` or after a confirmed cancel is visible in `11-job` and the
  audit, but it does not reach the conversation. This is deliberate.

## Verification

Run in CI against real PostgreSQL and a kind cluster, and in the queue checks of chapter 14. The
threshold is zero lost or duplicated eligible results and zero suppressed invocations.

1. Drop checkpoint `201`, expire the token and use [§4.5.2](../spec/04-planes-and-contracts.md#452-rules).
   Under unchanged access one job, one executor attempt and one logical continuation exist.
2. Delete the pod before lookup: a committed pause resumes once; a missing inline checkpoint
   never creates a resume. Check cancellation or the authorized step result under §10.14.3.
3. The executor emits the terminal event twice and the sweeper runs in between. There is one
   outcome, one continuation and one settlement.
4. An inline job finishes 1 ms after the inline wait expires, in both orders, 1,000 runs with random
   delays. Exactly one path wins: inline consumption without continuation or eligible checkpoint delivery.
5. Race job-only cancel with finish. Preserve the winning outcome and one eligible delivery.
   Separately Stop the turn or revoke, crash and sweep: settlement survives, no resume.
6. The leader is killed between the outcome insert and the continuation delivery. The new leader
   delivers once, and no `stale_epoch` write is committed.
7. The same `opk` with a changed `command` returns `operation_key_conflict` and an audit event. No
   job is created.
8. Expire a queued job with uncertain dispatch. No new launch; retain the hold until non-start
   or stop is proven and settlement is recorded. Late evidence cannot reopen the join.
9. Postflight `PO-JOB-01` runs a probe job and checks that its finish is joined to a probe
   checkpoint exactly once.

10. Lose creation ACK; substitute an object with the same name, delete it or send a stale
    attempt finish. No adoption by name, blind recreation, stale artifact or second settlement.
11. Delay original delivery past the sweeper retry and race both workers. One durable claim,
    one matched result; after suppression neither worker may start the Engine.

## Would change it

A queue that must scale beyond what the hub database can carry, with measured evidence from the
performance chapter. A move to an executor protocol that offers idempotent submission and
exactly-once completion callbacks itself. That would still not remove the join, only the sweeper's
executor checks.

Scope: the step/checkpoint join above is for runtime jobs only. Direct scheduled jobs use the exclusive occurrence link and same atomic enqueue without a continuation (§10.14.1).