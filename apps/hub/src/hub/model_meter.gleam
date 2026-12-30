//// The meter of a turn: what a model request checks in the transaction that
//// reserves its money, and whom it counts for.

import gleam/option.{type Option, None, Some}
import gleam/string
import hub/claimed_meter
import hub/loop_meter
import hub/model_record
import identity
import model_admission
import models
import pog
import sessions
import usage
import wisp

pub fn claimed(
  database: pog.Connection,
  grant: identity.Grant,
  route: models.Route,
) -> models.Meter {
  claimed_with_headroom(database, grant, route, 0)
}

pub fn claimed_with_headroom(
  database: pog.Connection,
  grant: identity.Grant,
  route: models.Route,
  payer_headroom_micro: Int,
) -> models.Meter {
  let leave = fn(transaction, billed) {
    claimed_meter.leave(transaction, grant.turn_id, billed, route)
  }
  guarded(
    database,
    grant,
    grant,
    Some(#(grant.turn_id, leave)),
    fn(request) { request.turn_id },
    payer_headroom_micro,
  )
}

/// The reviewer spends under its own billing turn, but on behalf of this
/// claim, and counts toward any loop that the claim is working for.
pub fn approver(
  database: pog.Connection,
  grant: identity.Grant,
  billed: String,
) -> models.Meter {
  let reviewer =
    identity.Grant(..grant, agent: "approval", tools: [], claim_number: 0)
  guarded(database, grant, reviewer, None, fn(_) { billed }, 0)
}

fn guarded(
  database: pog.Connection,
  grant: identity.Grant,
  recorded: identity.Grant,
  claimed: Option(#(String, usage.Headroom)),
  billed: fn(model_admission.Reservation) -> String,
  payer_headroom_micro: Int,
) -> models.Meter {
  model_admission.guarded_meter_with_headroom(
    database,
    lock_for_model(_, grant),
    claimed_meter.payers(_, grant.session_id),
    claimed,
    model_record.admitted(_, recorded),
    model_record.refused(database, recorded, _),
    fn(reason) {
      wisp.log_warning(
        "hold of " <> grant.turn_id <> " not returned: " <> reason,
      )
    },
    fn(transaction, request) {
      loop_meter.check(transaction, grant.turn_id, billed(request), request)
    },
    payer_headroom_micro,
  )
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
