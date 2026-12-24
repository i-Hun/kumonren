//// The meter of a turn: what a model request checks in the transaction that
//// reserves its money, and whom it counts for.

import gleam/list
import gleam/result
import gleam/string
import hub/model_record
import identity
import models
import people
import pog
import rights
import sessions
import wisp

pub fn claimed(db: pog.Connection, grant: identity.Grant) -> models.Meter {
  models.guarded_meter(
    db,
    lock_for_model(_, grant),
    payers(_, grant.session_id),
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
  use right <- result.map(
    session_right(rights.in_transaction(tx), session_id)
    |> result.map_error(model_record.unknown_rights),
  )
  let teams = list.filter(right.scopes, string.starts_with(_, "team/"))
  ["person/" <> right.person, ..teams]
}

/// What the owner of a session may use now. A session without an owner is the
/// local user's.
pub fn session_right(
  store: rights.Store,
  session_id: String,
) -> Result(rights.SessionRight, rights.Refusal) {
  rights.session_right(store, session_id:, otherwise: people.local_user.id)
}
