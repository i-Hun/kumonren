//// What this module needs from the outside. A port is a record of functions;
//// tests pass a fake, the application passes an adapter.

import gleam/option.{type Option}
import usage/domain

/// Why the store did not do a step.
pub type StoreError {
  /// A rule refused the request. Nothing was written.
  Refused(domain.Refusal)
  /// Not stored, or unknown. Repeat only with the same request key: a repeat
  /// may answer `AlreadySent`, and then the outcome is unknown, so the
  /// provider is not called.
  StoreUnavailable
  /// A defect. Sending again will not help.
  StoreDefect(detail: String)
}

/// Limits by account and period, everything else by request id. Each step
/// decides under a lock.
pub type Store {
  Store(
    set_budget: fn(String, String, Int) -> Result(Nil, StoreError),
    set_limit: fn(String, String, Option(Int)) -> Result(Nil, StoreError),
    reserve: fn(domain.Request) -> Result(domain.Step, StoreError),
    mark_sent: fn(String) -> Result(Nil, StoreError),
    sent_age_ms: fn(String) -> Result(Int, StoreError),
    settle: fn(String, domain.Measured) -> Result(domain.Step, StoreError),
    release: fn(String) -> Result(domain.Step, StoreError),
  )
}
