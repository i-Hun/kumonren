//// Public entry of the job queue. Other packages import only this file.
////
//// A job is delivered at least once. Its work must be safe to repeat.

import gleam/option.{type Option}
import gleam/otp/supervision.{type ChildSpecification}
import gleam/result
import jobs/claim/handler as claiming
import jobs/claim/postgres as claim_postgres
import jobs/domain
import jobs/enqueue/handler as enqueueing
import jobs/enqueue/postgres as enqueue_postgres
import jobs/finish/handler as finishing
import jobs/finish/postgres as finish_postgres
import jobs/ports
import jobs/worker
import pog

pub type JobStore =
  ports.JobStore

pub type Claim =
  domain.Claim

pub type Outcome =
  domain.Outcome

pub type Receipt {
  Enqueued
  /// The same job is already there, open or finished. Nothing was written.
  Repeated
}

pub type Failure {
  /// Not executed, or the outcome is unknown. Safe to call again.
  TryAgain
  /// A defect. Calling again will not help.
  Failed(detail: String)
}

pub type EnqueueRefusal {
  /// A name is empty or too long, there is a null character or no attempt.
  InvalidJob
  /// The key was already used for another payload.
  KeyReused
  NotEnqueued(Failure)
}

pub type FinishRefusal {
  /// The lease ran out and another worker took the job, or it is closed.
  ClaimLost
  NotRecorded(Failure)
}

/// The work is finished.
pub const done = domain.Done

/// Try again later, if an attempt is left.
pub fn retry(reason: String) -> Outcome {
  domain.Retry(reason)
}

/// Trying again will not help.
pub fn give_up(reason: String) -> Outcome {
  domain.GiveUp(reason)
}

pub fn postgres(db: pog.Connection) -> JobStore {
  ports.JobStore(
    claim: fn(queue, seconds) { claim_postgres.claim(db, queue, seconds) },
    finish: fn(claim, ending) { finish_postgres.finish(db, claim, ending) },
  )
}

/// Adds a job. Pass the connection of the transaction that makes the change,
/// then the change and its job are stored together or not at all.
pub fn enqueue(
  transaction: pog.Connection,
  queue queue: String,
  key key: String,
  payload payload: String,
  attempts attempts: Int,
) -> Result(Receipt, EnqueueRefusal) {
  let command = enqueueing.Command(queue:, key:, payload:, attempts:)
  case enqueueing.handle(enqueue_postgres.inserter(transaction), command) {
    Ok(enqueueing.Enqueued) -> Ok(Enqueued)
    Ok(enqueueing.Repeated) -> Ok(Repeated)
    Error(enqueueing.Rejected(_)) -> Error(InvalidJob)
    Error(enqueueing.KeyReused) -> Error(KeyReused)
    Error(enqueueing.Store(error)) -> Error(NotEnqueued(failure(error)))
  }
}

pub fn claim(
  store: JobStore,
  queue queue: String,
  lease_seconds lease_seconds: Int,
) -> Result(Option(Claim), Failure) {
  use refusal <- result.map_error(claiming.handle(
    store,
    claiming.Command(queue:, lease_seconds:),
  ))
  case refusal {
    claiming.LeaseTooShort -> Failed("a lease lasts at least one second")
    claiming.Store(error) -> failure(error)
  }
}

pub fn finish(
  store: JobStore,
  claim: Claim,
  outcome: Outcome,
) -> Result(Nil, FinishRefusal) {
  use refusal <- result.map_error(finishing.handle(store, claim, outcome))
  case refusal {
    finishing.ClaimLost -> ClaimLost
    finishing.Store(error) -> NotRecorded(failure(error))
  }
}

/// A process for a supervision tree that runs jobs of one queue one by one.
pub fn worker(
  store: JobStore,
  queue queue: String,
  lease_seconds lease_seconds: Int,
  idle_ms idle_ms: Int,
  run run: fn(Claim) -> Outcome,
) -> ChildSpecification(Nil) {
  worker.supervised(
    store,
    worker.Settings(queue:, lease_seconds:, idle_ms:),
    run,
  )
}

fn failure(error: ports.StoreError) -> Failure {
  case error {
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> Failed(detail)
  }
}
