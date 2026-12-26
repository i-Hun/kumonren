//// The meter of a turn: what a model request checks in the transaction that
//// reserves its money, and whom it counts for.

import gleam/string
import hub/claimed_meter
import hub/model_record
import identity
import models
import pog
import sessions
import wisp

pub fn claimed(db: pog.Connection, grant: identity.Grant) -> models.Meter {
  models.guarded_meter(
    db,
    lock_for_model(_, grant),
    claimed_meter.payers(_, grant.session_id),
    model_record.admitted(_, grant),
    model_record.refused(db, grant, _),
    fn(reason) {
      wisp.log_warning(
        "hold of " <> grant.turn_id <> " not returned: " <> reason,
      )
    },
  )
}

fn lock_for_model(
  tx: pog.Connection,
  grant: identity.Grant,
) -> Result(Nil, models.MeterError) {
  let identity.Grant(session_id:, turn_id:, claim_number:, ..) = grant
  case sessions.lock_claim(tx, session_id, turn_id, claim_number) {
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
