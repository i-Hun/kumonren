//// Failures of task operations, before conversion to the public refusal.

import tasks/domain

pub type Error {
  /// A rule refused the call. Nothing was written.
  Refused(domain.Refusal)
  /// Not stored, or unknown. Every call is safe to repeat.
  Unavailable
  /// A defect. Sending again will not help.
  Defect(detail: String)
}
