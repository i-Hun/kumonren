//// The meter of the model calls of a claimed turn.

import gleam/string
import hub/model_record
import identity
import models
import pog
import sessions

/// The accounts that a request of a session counts for.
pub type Payers =
  fn(pog.Connection, String) -> Result(List(String), models.MeterError)

/// Every send of a model is admitted while its turn holds the claim, and
/// counts for the accounts that `payers` names.
pub fn claimed(
  db: pog.Connection,
  payers: Payers,
  grant: identity.Grant,
) -> models.Meter {
  let lock = fn(tx) { lock_for_model(tx, payers, grant) }
  models.guarded_meter(
    db,
    lock,
    model_record.admitted(_, grant),
    model_record.refused(db, grant, _),
  )
}

fn lock_for_model(
  tx: pog.Connection,
  payers: Payers,
  grant: identity.Grant,
) -> Result(List(String), models.MeterError) {
  case sessions.lock_claim(tx, grant.turn_id, grant.claim_number) {
    Ok(_) -> payers(tx, grant.session_id)
    Error(refusal) ->
      Error(case refusal {
        sessions.ClaimLost -> models.admission_denied("claim_lost")
        sessions.TurnStopped -> models.admission_denied("turn_stopped")
        sessions.TurnFinished -> models.admission_denied("turn_finished")
        sessions.TryAgain -> models.meter_unavailable
        sessions.InvalidSessionId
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
