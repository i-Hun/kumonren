//// Who pays for a claimed turn, including the key of the program that asked.

import api_keys
import delegation
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/model_record
import hub/paying_session
import models
import people
import pog
import rights
import storage
import usage

/// Only the lead may spend its last request and the room for the answers.
/// The status line estimates this; the meter reads it under usage.lock_turn.
pub fn leave(
  database: pog.Connection,
  turn_id: String,
  billed: String,
  route: models.Route,
) -> Result(#(Int, Int), storage.Failure) {
  case billed == turn_id {
    True -> Ok(#(0, 0))
    False -> {
      use largest <- result.try(usage.largest_own_request(database, billed))
      use count <- result.map(delegation.open_parts(database, billed))
      let room =
        largest
        + models.maximum_for_bytes(route, count * delegation.answer_limit)
        - models.smallest_request_micro(route)
      #(room, 1)
    }
  }
}

/// What the owner of a session may use now. A session without an owner is the
/// local user's.
pub fn session_right(
  store: rights.Store,
  session_id: String,
) -> Result(rights.SessionRight, rights.Refusal) {
  rights.session_right(store, session_id:, otherwise: people.local_user.id)
}

/// A request counts for the owner, their teams and the key of the conversation.
pub fn payers(
  transaction: pog.Connection,
  session_id: String,
) -> Result(List(String), models.MeterError) {
  use right <- result.try(
    session_right(rights.in_transaction(transaction), session_id)
    |> result.map_error(model_record.unknown_rights),
  )
  let teams = list.filter(right.scopes, string.starts_with(_, "team/"))
  let people = ["person/" <> right.person, ..teams]
  use paying <- result.try(
    paying_session.of(transaction, session_id)
    |> result.replace_error(models.meter_unavailable),
  )
  case api_keys.payer(transaction, session_id: paying) {
    Ok(None) -> Ok(people)
    Ok(Some(payer)) -> Ok([api_keys.account(payer.key_id), ..people])
    Error(api_keys.TryAgain) -> Error(models.meter_unavailable)
    Error(api_keys.Failed(detail:)) -> Error(models.meter_refused(detail))
  }
}

/// A person and each of their teams at this moment.
pub fn accounts_of(
  transaction: pog.Connection,
  person: String,
) -> Result(List(String), models.MeterError) {
  rights.in_transaction(transaction)
  |> rights.scopes(person:, action: rights.Use)
  |> result.map(fn(scopes) {
    ["person/" <> person, ..list.filter(scopes, string.starts_with(_, "team/"))]
  })
  |> result.map_error(model_record.unknown_rights)
}
