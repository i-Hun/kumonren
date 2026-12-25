//// Ends the turns that must stop and whose engine is silent. Without it such a
//// turn would stay `stopping`: no engine may take it over.

import gleam/erlang/process.{type Subject}
import gleam/option.{None, Some}
import gleam/otp/actor
import gleam/otp/supervision
import gleam/string
import hub/guard
import sessions
import wisp

const every_ms = 2000

/// Two seconds pass between the end of a pass and the next one.
pub fn supervised(
  turns: sessions.TurnStore,
) -> supervision.ChildSpecification(Nil) {
  supervision.worker(fn() { start(turns, period_ms: every_ms) })
}

/// The first pass comes after `period_ms`. A crash costs one pass.
pub fn start(
  turns: sessions.TurnStore,
  period_ms period_ms: Int,
) -> actor.StartResult(Nil) {
  actor.new_with_initialiser(1000, fn(tick: Subject(Nil)) {
    process.send_after(tick, period_ms, Nil)
    actor.initialised(tick) |> Ok
  })
  |> actor.on_message(fn(tick, _) {
    guard.run("stopped turns not closed", fn() { report(pass(turns)) })
    process.send_after(tick, period_ms, Nil)
    actor.continue(tick)
  })
  |> actor.start
}

/// Ends such turns until none is left and returns their number.
pub fn pass(turns: sessions.TurnStore) -> Result(Int, sessions.Refusal) {
  close(turns, 0)
}

fn close(
  turns: sessions.TurnStore,
  closed: Int,
) -> Result(Int, sessions.Refusal) {
  case sessions.close_stopped(turns) {
    Ok(Some(_)) -> close(turns, closed + 1)
    Ok(None) -> Ok(closed)
    Error(refusal) -> Error(refusal)
  }
}

fn report(outcome: Result(Int, sessions.Refusal)) -> Nil {
  case outcome {
    Ok(_) -> Nil
    Error(refusal) ->
      case refusal {
        sessions.TryAgain ->
          wisp.log_warning(
            "stopped turns not closed: the database is unavailable",
          )
        sessions.ModelNotSelected
        | sessions.OtherModel
        | sessions.ModelUnavailable
        | sessions.InvalidSessionId
        | sessions.InvalidRequestKey
        | sessions.InvalidTurnId
        | sessions.InvalidClaimKey
        | sessions.InvalidCode
        | sessions.InvalidSandboxName
        | sessions.InvalidClaimNumber
        | sessions.InvalidLease
        | sessions.InvalidSequence
        | sessions.EmptyText
        | sessions.EmptyAnswer
        | sessions.NullCharacter
        | sessions.TextTooLong(_)
        | sessions.RequestKeyReused
        | sessions.TurnIdReused
        | sessions.UnknownMessage
        | sessions.UnknownTurn
        | sessions.UnknownSession
        | sessions.NotClaimed
        | sessions.ClaimLost
        | sessions.TurnFinished
        | sessions.TurnStopped
        | sessions.StopNotRequested
        | sessions.ClaimFinished
        | sessions.StoreDefect(_) ->
          wisp.log_error(
            "stopped turns not closed: " <> string.inspect(refusal),
          )
      }
  }
}
