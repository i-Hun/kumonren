//// Who pays for a claimed turn, including the key of the program that asked.

import api_keys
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
  tx: pog.Connection,
  session_id: String,
) -> Result(List(String), models.MeterError) {
  use right <- result.try(
    session_right(rights.in_transaction(tx), session_id)
    |> result.map_error(model_record.unknown_rights),
  )
  let teams = list.filter(right.scopes, string.starts_with(_, "team/"))
  let people = ["person/" <> right.person, ..teams]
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
