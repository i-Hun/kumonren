//// The meter of a turn: what a model request checks in the transaction that
//// reserves its money, and whom it counts for.

import gleam/option.{Some}
import gleam/string
import hub/claimed_meter
import hub/model_record
import identity
import models
import pog
import sessions
import wisp

pub fn claimed(
  database: pog.Connection,
) -> fn(identity.Grant, models.Route, Int) -> models.Meter {
  fn(grant, route, payer_headroom_micro) {
    let leave = fn(transaction, billed) {
      claimed_meter.leave(transaction, grant.turn_id, billed, route)
    }
    models.guarded_meter(
      database,
      lock_for_model(_, grant),
      claimed_meter.payers(_, grant.session_id),
      Some(#(grant.turn_id, leave)),
      model_record.admitted(_, grant),
      model_record.refused(database, grant, _),
      fn(reason) {
        wisp.log_warning(
          "hold of " <> grant.turn_id <> " not returned: " <> reason,
        )
      },
      payer_headroom_micro,
    )
  }
}

fn lock_for_model(
  transaction: pog.Connection,
  grant: identity.Grant,
) -> Result(Nil, models.MeterError) {
  let identity.Grant(session_id:, turn_id:, claim_number:, ..) = grant
  case sessions.lock_claim(transaction, session_id, turn_id, claim_number) {
    Ok(_) -> Ok(Nil)
    Error(refusal) ->
      Error(case refusal {
        sessions.ClaimLost -> models.admission_denied("claim_lost")
        sessions.TurnStopped -> models.admission_denied("turn_stopped")
        sessions.TurnFinished -> models.admission_denied("turn_finished")
        sessions.TryAgain -> models.meter_unavailable
        sessions.ModelNotSelected
        | sessions.OtherModel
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
        | sessions.TurnIdReused
        | sessions.UnknownMessage
        | sessions.UnknownTurn
        | sessions.UnknownSession
        | sessions.NotClaimed
        | sessions.StopNotRequested
        | sessions.ClaimFinished
        | sessions.StoreDefect(_) ->
          models.meter_refused(string.inspect(refusal))
      })
  }
}
