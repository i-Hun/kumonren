//// What this module needs from the outside.

import jobs/domain.{type NewJob, type Stored}

/// Why the store did not add the job.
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
