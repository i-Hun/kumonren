//// Slice: add a job once, in the transaction of the change that needs it.

import gleam/result
import jobs/domain.{type Invalid, Added, AlreadyThere}
import jobs/enqueue/postgres
import jobs/failure.{type StoreError}
import pog.{type Connection} as _

/// The job as it came. `handle` checks every value.
pub type Command {
  Command(queue: String, key: String, payload: String, attempts: Int)
}

/// The job is stored, by this call or by an earlier one.
pub type Receipt {
  Enqueued
  /// The same job is already there, open or finished. Nothing was written.
  Repeated
}

/// Why the job was not added.
pub type Refusal {
  Rejected(Invalid)
  /// The key was already used for another payload.
  KeyReused
  Store(StoreError)
}

/// A key belongs to one payload. The same job again is no error, also when it
/// is finished.
pub fn handle(
  transaction: Connection,
  command: Command,
) -> Result(Receipt, Refusal) {
  use job <- result.try(
    domain.new_job(
      queue: command.queue,
      key: command.key,
      payload: command.payload,
      attempts: command.attempts,
    )
    |> result.map_error(Rejected),
  )
  use stored <- result.try(
    postgres.insert(transaction, job) |> result.map_error(Store),
  )
  case stored {
    Added -> Ok(Enqueued)
    AlreadyThere(payload:) if payload == command.payload -> Ok(Repeated)
    AlreadyThere(..) -> Error(KeyReused)
  }
}
