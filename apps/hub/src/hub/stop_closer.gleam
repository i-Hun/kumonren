//// Ends the turns that must stop and whose engine is silent. Without it such a
//// turn would stay `stopping`: no engine may take it over.

import gleam/bool
import gleam/erlang/process.{type Subject}
import gleam/option.{None, Some}
import gleam/otp/actor
import gleam/otp/supervision
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/guard
import hub/stalls
import sessions
import storage
import turn_progress
import wisp

const every_ms = 2000

/// Two seconds pass between the end of a pass and the next one.
pub fn supervised(context: Context) -> supervision.ChildSpecification(Nil) {
  supervision.worker(fn() { start(context, period_ms: every_ms) })
}

/// The first pass comes after `period_ms`. A crash costs one pass.
pub fn start(
  context: Context,
  period_ms period_ms: Int,
) -> actor.StartResult(Nil) {
  actor.new_with_initialiser(1000, fn(tick: Subject(Nil)) {
    process.send_after(tick, period_ms, Nil)
    actor.initialised(tick) |> Ok
  })
  |> actor.on_message(fn(tick, _) {
    guard.run("turn inspection failed", fn() { report(pass(context)) })
    process.send_after(tick, period_ms, Nil)
    actor.continue(tick)
  })
  |> actor.start
}

/// Close explicit stops first. Only live, unblocked claims can then be stalled.
pub fn pass(context: Context) -> Result(Int, sessions.Refusal) {
  use closed <- result.try(close(context.turns, 0))
  case turn_progress.scan(context.database, context.stalls, stalls.review) {
    Ok(Nil) -> Ok(closed)
    Error(storage.Unavailable) -> Error(sessions.TryAgain)
    Error(storage.Constraint(name)) | Error(storage.Defect(name)) ->
      Error(sessions.StoreDefect(name))
  }
}

fn close(
  turns: sessions.TurnStore,
  closed: Int,
) -> Result(Int, sessions.Refusal) {
  use <- bool.guard(closed >= 64, Ok(closed))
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
            "turn inspection failed: the database is unavailable",
          )
        sessions.ModelNotSelected
        | sessions.OtherModel
        | sessions.OtherAgent
        | sessions.ModelUnavailable
        | sessions.AgentQuarantined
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
        | sessions.SharedConversation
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
          wisp.log_error("turn inspection failed: " <> string.inspect(refusal))
      }
  }
}
