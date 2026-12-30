//// Shutting a person out from the command line: their access, their roles and
//// their keys end. And letting them in again.

import api_keys
import audit
import browser
import gleam/result
import gleam/string
import hub/key_revocation
import mcp_hub
import people
import pog
import rights
import storage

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
  database: pog.Connection,
  person_id: String,
) -> Result(String, Failure) {
  use done <- result.try(shut_out(database, person_id))
  // Once more: whoever came back from a provider before the commit still counted
  // as active and kept a key.
  mcp_hub.person_keys.forget(database, person_id)
  |> result.try(fn(_) { browser.forget(database, person_id) })
  |> result.replace(done)
  |> result.map_error(NotStored)
}

/// Lets a person sign in, for the first time or again.
pub fn enable(
  database: pog.Connection,
  person_id: String,
) -> Result(String, people.Refusal) {
  people.enable(people.postgres(database), person_id:, by: audit.Installation)
  |> result.replace(person_id <> " may sign in now. This gives no role back.")
}

fn shut_out(
  database: pog.Connection,
  person_id: String,
) -> Result(String, Failure) {
  use transaction <- storage.transaction(database, on_failure: NotStored)
  use _ <- result.try(
    people.disable(
      people.in_transaction(transaction),
      person_id:,
      by: audit.Installation,
    )
    |> result.map_error(PersonRefused),
  )
  use _ <- result.try(
    mcp_hub.person_keys.forget(transaction, person_id)
    |> result.map_error(NotStored),
  )
  use _ <- result.try(
    browser.forget(transaction, person_id) |> result.map_error(NotStored),
  )
  use _ <- result.try(
    key_revocation.revoke_of(transaction, person_id, by: audit.Installation)
    |> result.map_error(unrevoked),
  )
  rights.remove_person(
    rights.in_transaction(transaction),
    member: person_id,
    by: installation,
  )
  |> result.replace(
    person_id
    <> " is shut out and has no role or key any more. Keys of teams that they made still work.",
  )
  |> result.map_error(RightsRefused)
}

fn unrevoked(failure: key_revocation.Unrevoked) -> Failure {
  case failure {
    key_revocation.Keys(trouble) -> KeysNotRevoked(trouble)
    key_revocation.NotStored(failure) -> NotStored(failure)
  }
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
    | people.AwaitingApproval
    | people.Failed(_) -> string.inspect(refusal)
  }
}
