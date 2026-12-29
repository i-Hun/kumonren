//// Why a slice of a session refused a request. One type for all slices; the
//// `store_refusal` of a slice says which decisions it expects.

import sessions/domain

/// A slice turns every answer of its store that it does not expect into
/// `StoreDefect`.
pub type Refusal {
  Rejected(domain.Invalid)
  /// The request key was already used for another text.
  RequestKeyReused
  UnknownMessage
  TurnIdReused
  UnknownTurn
  UnknownSession
  NotClaimed
  /// Another engine has the turn, or the lease of this claim ran out.
  ClaimLost
  ClaimFinished
  TurnFinished
  TurnStopped
  StopNotRequested
  TryAgain
  StoreDefect(detail: String)
}
