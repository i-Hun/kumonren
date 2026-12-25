//// Shutting a person out from the command line: their access, their roles and
//// their keys end.

import api_keys
import audit
import gleam/list
import gleam/option.{Some}
import gleam/result
import gleam/string
import hub/record
import mcp_hub
import people
import pog
import rights
import storage
import webhooks

/// Who is written in the record of the rights.
const installation = "installation"

/// Why the person was not shut out, or not wholly.
pub type Failure {
  NotStored(storage.Failure)
  PersonRefused(people.Refusal)
  KeysNotRevoked(api_keys.Trouble)
  RightsRefused(rights.Refusal)
}

/// Access, roles and keys go in one step or in none: those of programs and those
/// that the person has at MCP servers.
pub fn disable(
  db: pog.Connection,
  person_id: String,
) -> Result(String, Failure) {
  use done <- result.try(shut_out(db, person_id))
  // Once more: whoever came back from a provider before the commit still counted
  // as active and kept a key.
  mcp_hub.person_keys.forget(db, person_id)
  |> result.replace(done)
  |> result.map_error(NotStored)
}

fn shut_out(db: pog.Connection, person_id: String) -> Result(String, Failure) {
  use tx <- storage.transaction(db, on_failure: NotStored)
  use _ <- result.try(
    people.disable(people.in_transaction(tx), person_id:)
    |> result.map_error(PersonRefused),
  )
  use _ <- result.try(revoke_keys(tx, person_id))
  use _ <- result.try(
    mcp_hub.person_keys.forget(tx, person_id) |> result.map_error(NotStored),
  )
  rights.remove_person(
    rights.in_transaction(tx),
    member: person_id,
    by: installation,
  )
  |> result.replace(
    person_id
    <> " is shut out and has no role or key any more. Keys of teams that they made still work.",
  )
  |> result.map_error(RightsRefused)
}

/// Enabling the person again brings no key back.
fn revoke_keys(tx: pog.Connection, person_id: String) -> Result(Nil, Failure) {
  use revoked <- result.try(
    api_keys.revoke_of(tx, owner: api_keys.Person(person_id))
    |> result.map_error(KeysNotRevoked),
  )
  use id <- list.try_each(revoked)
  use Nil <- result.try(
    webhooks.turn_off(tx, key_id: id) |> result.map_error(NotStored),
  )
  let entry =
    record.action(
      audit.Installation,
      Some(person_id),
      "key.revoked",
      "key/" <> id,
      audit.Allowed,
    )
  audit.record_action(tx, entry) |> result.map_error(NotStored)
}

/// For the terminal.
pub fn failure_to_string(failure: Failure) -> String {
  case failure {
    NotStored(failure) -> string.inspect(failure)
    PersonRefused(refusal) -> person_refusal(refusal)
    KeysNotRevoked(trouble) -> string.inspect(trouble)
    RightsRefused(refusal) -> string.inspect(refusal)
  }
}

/// For the terminal.
pub fn person_refusal(refusal: people.Refusal) -> String {
  case refusal {
    people.UnknownPerson -> "no such person"
    people.LocalUser -> "the local user cannot be shut out"
    people.TryAgain(detail:) -> "no answer: " <> detail
    people.NotSignedIn
    | people.AttemptRefused
    | people.ProviderRefused(_)
    | people.PersonDisabled
    | people.Failed(_) -> string.inspect(refusal)
  }
}
