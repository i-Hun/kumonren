//// Failures returned by approval storage.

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
