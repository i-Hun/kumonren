//// The meter of the model requests of a claimed turn, and who pays for them.

import gleam/list
import gleam/result
import gleam/string
import hub/model_record
import hub/person_answers
import identity
import models
import pog
import rights
import sessions

/// Admits a request only while the claim of the grant is the newest one.
pub fn build(db: pog.Connection, grant: identity.Grant) -> models.Meter {
  let lock = fn(tx) { lock_for_model(tx, grant) }
  models.guarded_meter(
    db,
    lock,
    model_record.admitted(_, grant),
    model_record.refused(db, grant, _),
  )
}

fn lock_for_model(
  tx: pog.Connection,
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

/// The accounts that a request of this session counts for: its owner and each
/// of their teams at this moment. A session without an owner is the local
/// user's, as in `hub/access`.
pub fn payers(
  tx: pog.Connection,
  session_id: String,
) -> Result(List(String), models.MeterError) {
  let store = rights.in_transaction(tx)
  let found = {
    use person <- result.try(
      rights.session_owner(store, session_id:) |> person_answers.or_local,
    )
    use scopes <- result.map(rights.scopes(store, person:, action: rights.Use))
    ["person/" <> person, ..list.filter(scopes, string.starts_with(_, "team/"))]
  }
  result.map_error(found, model_record.unknown_rights)
}
