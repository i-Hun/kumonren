//// Public entry for a write that needs a turn which goes on, not the claim that
//// began the work. Only a result that is paid for already may ask here.
//// Everything else holds a claim: see `sessions.hold_claim`.

import gleam/option.{None, Some}
import gleam/result
import pog
import sessions
import sessions/domain
import sessions/ports
import sessions/store

/// Locks the session and the turn until the commit and refuses a turn that was
/// stopped or has ended. It moves no lease and gives no right to go on with the
/// turn.
pub fn lock(
  transaction: pog.Connection,
  session_id session_id: String,
  turn_id turn_id: String,
) -> Result(Nil, sessions.Refusal) {
  use content <- result.try(
    store.locked_turn(transaction, turn_id)
    |> result.map_error(fn(error) {
      case error {
        ports.StoreUnavailable -> sessions.TryAgain
        ports.StoreDefect(detail:) -> sessions.StoreDefect(detail)
        ports.StoreRefused(_) -> sessions.StoreDefect("turn lock refused")
      }
    }),
  )
  case content {
    Some(turn) if turn.session_id == session_id ->
      case turn.state {
        domain.Running | domain.Waiting -> Ok(Nil)
        domain.Stopping | domain.Stopped -> Error(sessions.TurnStopped)
        domain.Done(..) | domain.Failed(..) -> Error(sessions.TurnFinished)
      }
    Some(_) | None -> Error(sessions.UnknownTurn)
  }
}
