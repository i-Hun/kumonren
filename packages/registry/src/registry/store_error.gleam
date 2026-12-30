//// Typed failures shared by registry operations.

import registry/domain

/// Why the store did not do a step.
pub type StoreError {
  /// A rule refused the call. Nothing was written.
  Refused(domain.Refusal)
  /// Not stored, or unknown. The same call may be sent again.
  StoreUnavailable
  /// A defect. Sending again will not help.
  StoreDefect(detail: String)
}
