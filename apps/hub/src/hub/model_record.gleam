//// What an admitted or refused model request leaves in the action log: the
//// turn and a fixed reason. Never its input.

import audit
import gleam/dict
import gleam/option.{type Option, Some}
import gleam/result
import gleam/string
import identity
import models
import people
import pog
import rights
import storage
import wisp

const name = "model.request"

/// In the transaction that admits the request.
pub fn admitted(
  tx: pog.Connection,
  grant: identity.Grant,
) -> Result(Nil, models.MeterError) {
  use owner <- result.try(case owner(tx, grant) {
    Ok(owner) -> Ok(owner)
    Error(rights.TryAgain) -> Error(models.meter_unavailable)
    Error(refusal) -> Error(models.meter_refused(string.inspect(refusal)))
  })
  audit.record_action(tx, entry(grant, Some(owner), audit.Allowed, []))
  |> result.map_error(fn(failure) {
    case failure {
      storage.Unavailable -> models.meter_unavailable
      _ -> models.meter_refused(string.inspect(failure))
    }
  })
}

/// The refusal stands also when the entry cannot be written.
pub fn refused(
  db: pog.Connection,
  grant: identity.Grant,
  reason: String,
) -> Nil {
  let owner = option.from_result(owner(db, grant))
  let facts = [#("reason", audit.Code(reason))]
  case audit.record_action(db, entry(grant, owner, audit.Denied, facts)) {
    Ok(Nil) -> Nil
    Error(failure) ->
      wisp.log_error("action not recorded: " <> string.inspect(failure))
  }
}

fn owner(
  db: pog.Connection,
  grant: identity.Grant,
) -> Result(String, rights.Refusal) {
  case
    rights.session_owner(
      rights.in_transaction(db),
      session_id: grant.session_id,
    )
  {
    Error(rights.NotFound) -> Ok(people.local_user.id)
    other -> other
  }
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
