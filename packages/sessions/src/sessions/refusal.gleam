//// Why a slice of a session refused a request, and shared refusal mapping.

import sessions/domain
import sessions/ports.{type StoreError}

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

pub fn message_store(error: StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> StoreDefect(detail)
    // The message store never refuses a decision; only the turn store does.
    ports.StoreRefused(_) -> StoreDefect("message store refused")
  }
}

/// Refusals shared by renewal, completion and failure of a claimed turn.
pub fn claimed_turn(error: StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> StoreDefect(detail)
    ports.StoreRefused(domain.NotClaimed) -> NotClaimed
    ports.StoreRefused(domain.ClaimLost) -> ClaimLost
    ports.StoreRefused(domain.TurnFinished) -> TurnFinished
    ports.StoreRefused(domain.TurnStopped) -> TurnStopped
    ports.StoreRefused(domain.UnknownTurn) -> UnknownTurn
    ports.StoreRefused(domain.UnknownMessage)
    | ports.StoreRefused(domain.TurnIdReused)
    | ports.StoreRefused(domain.ClaimFinished)
    | ports.StoreRefused(domain.SandboxBusy)
    | ports.StoreRefused(domain.UnknownSession)
    | ports.StoreRefused(domain.StopNotRequested)
    | ports.StoreRefused(domain.Retry) -> StoreDefect("unexpected refusal")
  }
}
