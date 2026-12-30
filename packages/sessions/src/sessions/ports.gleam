//// Failures reported by PostgreSQL adapters to their slices.

import sessions/domain

/// Why the store did not do a step.
pub type StoreError {
  /// Not stored, or unknown. Safe to send again with the same request key.
  StoreUnavailable
  /// A defect. Sending again will not help.
  StoreDefect(detail: String)
  /// The transaction refused the request. The decision is final.
  StoreRefused(domain.Refusal)
}
