//// Slice: take the next free job of a queue for a limited time.

import gleam/option.{type Option}
import jobs/domain.{type Claim}
import jobs/ports.{type JobStore, type StoreError}

pub type Command {
  Command(queue: String, lease_seconds: Int)
}

pub type Refusal {
  /// Without a lease two workers could hold the same job.
  LeaseTooShort
  Store(StoreError)
}

pub fn handle(
  store: JobStore,
  command: Command,
) -> Result(Option(Claim), Refusal) {
  case command.lease_seconds < 1 {
    True -> Error(LeaseTooShort)
    False ->
      case store.claim(command.queue, command.lease_seconds) {
        Ok(claim) -> Ok(claim)
        Error(error) -> Error(Store(error))
      }
  }
}
