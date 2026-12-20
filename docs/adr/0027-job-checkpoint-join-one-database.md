# ADR-0027: Job/checkpoint join, hub and Oban in one database

Status: accepted (20 December 2026).

Closes review **B07**: uniqueness of `(subject, operation key)` with a request hash check; the job
record, its link to the step and the Oban enqueue in one transaction; exactly one continuation
whichever half of the join arrives first; a sweeper for unpaired halves after a crash; a defined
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
2. **Operation key uniqueness.** `(subject, operation_key)` is unique in `operations` and in `jobs`.
   `subject` is the agent id of the turn token; `operation_key` is the JobSpec's `idempotency_key`
   (`opk_…`), assigned by the runtime before the first attempt
   ([ADR-0026](0026-hub-leadership-sessions-epoch.md)). Each row stores the request hash (canonical
   JSON of the spec). A retry with the same key and hash returns the stored response. A retry with
   the same key and a different hash is `409 operation_key_conflict` and an audit event.
3. **Submit in one transaction.** On `POST /v1/turns/{turn_id}/checkpoints` with
   `kind: pending_job`, the hub runs one transaction. It checks the epoch, the `Authorizer` and the
   budget. It inserts the operation row and the job row (`submitted`) with the step link
   (`turn_id`, `step_seq`, `tool_call_id`) and the `pending_job` checkpoint with its deadline. It
   also inserts the Oban `compute_admit` job. A job without its dispatch, a dispatch without its
   job, or a checkpoint without its job cannot exist. On this default path the finish cannot
   precede the checkpoint.
4. **Inline wait.** With `wait: inline` the job is submitted without a checkpoint, in the same
   single transaction otherwise. If the inline wait (at most 60 s) expires, the runtime creates a
   `pending_job` checkpoint referencing the existing `job_id`. Either half may then come first.
   If terminal polling already selected inline delivery, replay the authorized result instead
   ([§10.14.3](../spec/10-models-and-compute.md#10143-inline-wait-converted-to-a-checkpoint)).
5. **One outcome.** `job_outcomes` has primary key `job_id`. The first terminal write wins
   (`ON CONFLICT DO NOTHING`); later terminal events are audit `late_event` rows only.
6. **One continuation.** `continuations` has unique `checkpoint_id` and unique `job_id`. It is
   inserted together with its Oban delivery job (unique on `checkpoint_id`) in one transaction.
7. **Serialized join.** Every transaction that can complete the pair (outcome, checkpoint creation
   for an existing job, checkpoint deadline, cancel) first takes `SELECT … FOR UPDATE` on the job
   row. The transaction that finds both halves creates the continuation. The other one finds the
   continuation already present and does nothing.
8. **Cancel versus finish.** Cancel sets `cancel_requested_at`, moves a non-terminal job to
   `cancelling` and asks the executor to stop. The first terminal write under the row lock decides.
   If the executor confirms the stop first, the outcome is `cancelled`. If the job finished first,
   the real outcome is kept with `cancel_requested: true`. A cancel of a terminal job returns `409`
   with the stored outcome. In each case the conversation resumes exactly once. A revocation of the
   principal cancels the job and does **not** resume the conversation
   ([ADR-0022](0022-background-start-check-and-revocation.md)).
9. **Checkpoint deadline.** The deadline is a third possible finish. The deadline worker writes
   outcome `expired` if none exists, requests cancel and creates the continuation. A real outcome
   arriving later is a `late_event`.
10. **Sweeper.** The Oban cron worker `compute_join_sweeper` runs every 60 s on the leader,
    epoch-checked. It pairs an outcome and a checkpoint that have no continuation. It re-enqueues
    admission for a job without an Oban job. It records `result.json` or `executor_lost` for a job
    whose Kubernetes object has vanished. It deletes orphan `kj-*` objects after 10 min, resolves
    checkpoints past their deadline and re-delivers continuations not delivered for 10 min.
11. **Idempotent executor.** Kubernetes Jobs are named `kj-<job_id>`. A repeated `create` gets
    `AlreadyExists` and adopts the object. Retries are made by the hub, not by `backoffLimit`.
12. Every transaction above starts with the epoch check of ADR-0026, so a deposed leader cannot
    complete a join.

The full contract, including crash points and the screen `11-job`, is in
[../spec/10-models-and-compute.md#1014-job--checkpoint-join-b07](../spec/10-models-and-compute.md#1014-job--checkpoint-join-b07).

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
threshold is zero lost and zero duplicated continuations.

1. A fault proxy drops the `201` of the checkpoint call. The runtime retries, and exactly one job
   row, one Kubernetes Job and one continuation exist.
2. As 1, with the pod deleted before the retry. The turn ends `paused` and the conversation resumes
   once.
3. The executor emits the terminal event twice and the sweeper runs in between. There is one
   outcome, one continuation and one settlement.
4. An inline job finishes 1 ms after the inline wait expires, in both orders, 1,000 runs with random
   delays. There is one continuation in every run.
5. A cancel is issued at random offsets around the natural end of a job, 1,000 runs. Each run has
   one outcome and one resume, with a payload matching the outcome.
6. The leader is killed between the outcome insert and the continuation delivery. The new leader
   delivers once, and no `stale_epoch` write is committed.
7. The same `opk` with a changed `command` returns `operation_key_conflict` and an audit event. No
   job is created.
8. A job stuck in the queue past its checkpoint deadline resolves as `expired`. It is cancelled and
   its hold is released.
9. Postflight `PO-JOB-01` runs a probe job and checks that its finish is joined to a probe
   checkpoint exactly once.

## Would change it

A queue that must scale beyond what the hub database can carry, with measured evidence from the
performance chapter. A move to an executor protocol that offers idempotent submission and
exactly-once completion callbacks itself. That would still not remove the join, only the sweeper's
executor checks.

Scope: the step/checkpoint join above is for runtime jobs only. Direct scheduled jobs use the exclusive occurrence link and same atomic enqueue without a continuation (§10.14.1).
