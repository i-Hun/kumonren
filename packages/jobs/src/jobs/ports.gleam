//// What this module needs from the outside.

import gleam/option.{type Option}
import jobs/domain.{type Claim, type Ending, type NewJob, type Stored}

pub type StoreError {
  /// Not executed, or the outcome is unknown.
  StoreUnavailable
  /// A defect. Trying again will not help.
  StoreDefect(detail: String)
}

/// Adds a job inside the transaction of the caller.
pub type JobInserter {
  JobInserter(insert: fn(NewJob) -> Result(Stored, StoreError))
}

pub type JobStore {
  JobStore(
    claim: fn(String, Int) -> Result(Option(Claim), StoreError),
    /// `False` when the attempt no longer holds the job.
    finish: fn(Claim, Ending) -> Result(Bool, StoreError),
  )
}
