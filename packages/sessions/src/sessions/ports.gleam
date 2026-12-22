//// What this module needs from the outside. A port is a record of functions;
//// tests pass a fake, the application passes an adapter.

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
  )
}
