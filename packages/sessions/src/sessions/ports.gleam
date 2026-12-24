//// What this module needs from the outside. A port is a record of functions;
//// tests pass a fake, the application passes an adapter.

import gleam/option.{type Option}
import sessions/domain

pub type StoreError {
  /// Not stored, or unknown. Safe to send again with the same request key.
  StoreUnavailable
  /// A defect. Sending again will not help.
  StoreDefect(detail: String)
  /// The transaction refused the request. The decision is final.
  StoreRefused(domain.Refusal)
}

pub type MessageStore {
  MessageStore(append: fn(domain.Message) -> Result(domain.Stored, StoreError))
}

pub type TurnStore {
  TurnStore(
    open: fn(domain.Open) -> Result(domain.Opened, StoreError),
    claim: fn(domain.Claim) -> Result(domain.Claimed, StoreError),
    renew: fn(domain.Renew) -> Result(Nil, StoreError),
    complete: fn(domain.Complete) -> Result(domain.Completed, StoreError),
    fail: fn(domain.Fail) -> Result(domain.Failed, StoreError),
    read: fn(domain.Read) -> Result(List(domain.Entry), StoreError),
    stop: fn(domain.Stop) -> Result(domain.StopOutcome, StoreError),
    confirm_stop: fn(domain.Confirm) -> Result(domain.StopConfirmed, StoreError),
    /// Ends at most one turn whose engine is silent and returns its id.
    /// For a restored database: ends every turn that has not ended, queued
    /// messages included, and gives their number.
    end_unfinished: fn() -> Result(Int, StoreError),
    close_stopped: fn() -> Result(Option(String), StoreError),
  )
}
