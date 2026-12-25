//// The meter of a claimed turn: a model request is paid only while the claim
//// lives, and counts for the owner of the session and their teams, and for the
//// key of a program when one asked.

import api_keys
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/model_record
import hub/paying_session
import hub/person_answers
import identity
import models
import pog
import rights
import sessions

pub fn meter(db: pog.Connection, grant: identity.Grant) -> models.Meter {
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

/// The accounts that a request of this session counts for: its owner and each
/// of their teams at this moment, and the key of the program that has this
/// conversation. A session without an owner is the local user's, as in
/// `hub/access`.
pub fn payers(
  tx: pog.Connection,
  session_id: String,
) -> Result(List(String), models.MeterError) {
  use owner <- result.try(
    rights.in_transaction(tx)
    |> rights.session_owner(session_id:)
    |> person_answers.or_local
    |> result.map_error(model_record.unknown_rights),
  )
  use people <- result.try(accounts_of(tx, owner))
  use paying <- result.try(
    paying_session.of(tx, session_id)
    |> result.replace_error(models.meter_unavailable),
  )
  case api_keys.payer(tx, session_id: paying) {
    Ok(None) -> Ok(people)
    Ok(Some(payer)) -> Ok([api_keys.account(payer.key_id), ..people])
    Error(api_keys.TryAgain) -> Error(models.meter_unavailable)
    Error(api_keys.Failed(detail:)) -> Error(models.meter_refused(detail))
  }
}

/// A person and each of their teams at this moment.
pub fn accounts_of(
  tx: pog.Connection,
  person: String,
) -> Result(List(String), models.MeterError) {
  rights.in_transaction(tx)
  |> rights.scopes(person:, action: rights.Use)
  |> result.map(fn(scopes) {
    ["person/" <> person, ..list.filter(scopes, string.starts_with(_, "team/"))]
  })
  |> result.map_error(model_record.unknown_rights)
}
