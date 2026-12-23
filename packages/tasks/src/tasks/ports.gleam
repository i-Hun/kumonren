//// What this module needs from the outside. A port is a record of functions;
//// tests pass a fake, the application passes an adapter.

import tasks/domain

pub type StoreError {
  /// A rule refused the call. Nothing was written.
  Refused(domain.Refusal)
  /// Not stored, or unknown. Every call is safe to repeat.
  StoreUnavailable
  /// A defect. Sending again will not help.
  StoreDefect(detail: String)
}

pub type Store {
  Store(
    create: fn(domain.NewTask) -> Result(domain.Step, StoreError),
    /// The board id and the task id.
    get: fn(String, String) -> Result(domain.Task, StoreError),
    /// The board id.
    list: fn(String) -> Result(List(domain.Task), StoreError),
    /// The board id and the task id.
    waiting_for: fn(String, String) -> Result(List(String), StoreError),
    change_link: fn(domain.Link, domain.LinkChange) ->
      Result(domain.Step, StoreError),
    claim: fn(domain.ClaimRequest) -> Result(domain.Lease, StoreError),
    /// The attempt and the new time to live in seconds.
    heartbeat: fn(domain.Attempt, Int) -> Result(domain.Lease, StoreError),
    end_attempt: fn(domain.Attempt, domain.Ending) ->
      Result(domain.Step, StoreError),
    answer: fn(domain.Attempt, domain.Answer) -> Result(domain.Step, StoreError),
    /// The board id and the task id.
    cancel: fn(String, String) -> Result(domain.Step, StoreError),
  )
}
