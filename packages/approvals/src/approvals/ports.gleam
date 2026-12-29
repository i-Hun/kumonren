//// What this module needs from the outside. A port is a record of functions;
//// tests pass a fake, the application passes an adapter.

import approvals/domain

/// Why the store did not do a step. None of them permits an action.
pub type StoreError {
  /// A rule refused the call. Nothing was written.
  Refused(domain.Refusal)
  /// Not stored, or unknown. A repeat of `use_once` may answer `AlreadyUsed`,
  /// and then the action is not run.
  StoreUnavailable
  /// A defect. Sending again will not help.
  StoreDefect(detail: String)
}

/// Each function decides and writes under the lock of the request.
pub type Store {
  Store(
    request: fn(domain.Request) -> Result(Nil, StoreError),
    decide: fn(domain.Answer) -> Result(domain.Step, StoreError),
    /// The request id and the action that is about to run.
    use_once: fn(String, domain.Action) -> Result(Nil, StoreError),
    /// The request id and the turn that owns it.
    cancel: fn(String, String) -> Result(domain.Step, StoreError),
  )
}
