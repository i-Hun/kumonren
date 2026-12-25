//// Public entry of the job queue. Other packages import only this file.
////
//// A job is delivered at least once. Its work must be safe to repeat.

import gleam/otp/supervision.{type ChildSpecification}
import jobs/domain
import jobs/enqueue/handler as enqueueing
import jobs/enqueue/postgres as enqueue_postgres
import jobs/ports
import jobs/worker
import pog

pub type Claim =
  domain.Claim

pub type Outcome =
  domain.Outcome

pub type Worker =
  domain.Worker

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

/// The work is finished.
pub const done = domain.Done

/// Try again later, if an attempt is left. The reason is stored with the job
/// and stays there: no secrets or personal data.
pub fn retry(reason: String) -> Outcome {
  domain.Retry(reason)
}

/// Trying again will not help. The reason is stored as in `retry`.
pub fn give_up(reason: String) -> Outcome {
  domain.GiveUp(reason)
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

/// Describes who runs the jobs of one queue, one by one. An attempt is cut one
/// second before `lease_seconds` end, so a lease lasts at least two seconds.
/// The cut is an exit signal: `run` must not trap exits.
/// `idle_ms` is the pause between two looks for new jobs.
pub fn worker(
  queue queue: String,
  lease_seconds lease_seconds: Int,
  idle_ms idle_ms: Int,
  run run: fn(Claim) -> Outcome,
) -> Worker {
  domain.Worker(queue:, lease_seconds:, idle_ms:, run:)
}

/// All workers of this node, for its supervision tree. Every node of one
/// database starts the same workers: a job of a dead node goes to another one
/// after the longest lease, and any node may be the one that decides it.
pub fn supervised(
  database_url: String,
  workers: List(Worker),
) -> ChildSpecification(Nil) {
  supervised_as("kumonren_jobs", database_url, workers)
}

/// Like `supervised`, for tests with several copies of the workers in one VM:
/// each copy needs a name of its own. The name becomes an atom.
pub fn supervised_as(
  instance: String,
  database_url: String,
  workers: List(Worker),
) -> ChildSpecification(Nil) {
  supervision.supervisor(fn() { worker.start(instance, database_url, workers) })
}

fn failure(error: ports.StoreError) -> Failure {
  case error {
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> Failed(detail)
  }
}
