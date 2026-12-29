//// What an admitted or refused model request leaves in the action log: the
//// turn and a fixed reason. Never its input.

import audit
import gleam/dict
import gleam/option.{type Option, Some}
import gleam/result
import gleam/string
import hub/person_answers
import identity
import models
import pog
import rights
import storage
import wisp

const name = "model.request"

/// In the transaction that admits the request.
pub fn admitted(
  transaction: pog.Connection,
  grant: identity.Grant,
) -> Result(Nil, models.MeterError) {
  use owner <- result.try(
    owner(transaction, grant) |> result.map_error(unknown_rights),
  )
  audit.record_action(transaction, entry(grant, Some(owner), audit.Allowed, []))
  |> result.map_error(fn(failure) {
    case failure {
      storage.Unavailable -> models.meter_unavailable
      storage.Constraint(_) | storage.Defect(_) ->
        models.meter_refused(string.inspect(failure))
    }
  })
}

/// Whom the request counts for is not known.
pub fn unknown_rights(refusal: rights.Refusal) -> models.MeterError {
  case refusal {
    rights.TryAgain -> models.meter_unavailable
    rights.Invalid(_)
    | rights.NotFound
    | rights.Denied
    | rights.TeamExists
    | rights.RoleChanged
    | rights.LastAdministrator
    | rights.AdministratorExists
    | rights.Failed(_) -> models.meter_refused(string.inspect(refusal))
  }
}

/// The refusal stands also when the entry cannot be written.
pub fn refused(
  database: pog.Connection,
  grant: identity.Grant,
  reason: String,
) -> Nil {
  let owner = option.from_result(owner(database, grant))
  let facts = [#("reason", audit.Code(reason))]
  case audit.record_action(database, entry(grant, owner, audit.Denied, facts)) {
    Ok(Nil) -> Nil
    Error(failure) ->
      wisp.log_error("action not recorded: " <> string.inspect(failure))
  }
}

fn owner(
  database: pog.Connection,
  grant: identity.Grant,
) -> Result(String, rights.Refusal) {
  rights.in_transaction(database)
  |> rights.session_owner(session_id: grant.session_id)
  |> person_answers.or_local
}

fn entry(
  grant: identity.Grant,
  owner: Option(String),
  outcome: audit.Outcome,
  facts: List(#(String, audit.Fact)),
) -> audit.Action {
  audit.Action(
    actor: audit.Engine,
    on_behalf_of: owner,
    name:,
    target: "turn/" <> grant.turn_id,
    outcome:,
    facts: dict.from_list([#("turn_id", audit.Code(grant.turn_id)), ..facts]),
  )
}
