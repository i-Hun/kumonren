//// What whoever runs the installation does to its people from the command line:
//// `people`, `administrator ID`, `disable ID` and `enable ID`. The database
//// password is the only right that is asked for.

import gleam/bool
import gleam/list
import gleam/result
import gleam/string
import people
import pog
import rights
import storage

/// Who is written in the record of the rights.
const installation = "installation"

pub type Command {
  ListPeople
  NameAdministrator(person_id: String)
  Disable(person_id: String)
  Enable(person_id: String)
}

pub fn parse(arguments: List(String)) -> Result(Command, Nil) {
  case arguments {
    ["people"] -> Ok(ListPeople)
    ["administrator", person_id] -> Ok(NameAdministrator(person_id:))
    ["disable", person_id] -> Ok(Disable(person_id:))
    ["enable", person_id] -> Ok(Enable(person_id:))
    _ -> Error(Nil)
  }
}

/// The text to print. After an `Error` nothing has changed.
pub fn run(db: pog.Connection, command: Command) -> Result(String, String) {
  case command {
    ListPeople ->
      people.everybody(people.postgres(db))
      |> result.map(fn(everybody) {
        list.map(everybody, line) |> string.join("\n")
      })
      |> result.map_error(person_refusal)
    NameAdministrator(person_id:) -> name_administrator(db, person_id)
    Disable(person_id:) -> disable(db, person_id)
    Enable(person_id:) ->
      people.enable(people.postgres(db), person_id:)
      |> result.replace(
        person_id <> " may sign in again. Their roles do not come back.",
      )
      |> result.map_error(person_refusal)
  }
}

/// People choose their names, so a name is quoted: it must not steer a terminal
/// or look like another line.
fn line(listed: people.Listed) -> String {
  let people.Listed(person:, disabled:, active:) = listed
  let state = case disabled, active {
    True, _ -> "disabled"
    False, True -> "active"
    False, False -> "signed out"
  }
  [
    person.id,
    state,
    string.inspect(person.name),
    string.inspect(person.subject),
  ]
  |> string.join("  ")
}

fn name_administrator(
  db: pog.Connection,
  person_id: String,
) -> Result(String, String) {
  use tx <- storage.transaction(db, on_failure: string.inspect)
  use active <- result.try(
    people.is_active(people.in_transaction(tx), person_id:)
    |> result.map_error(person_refusal),
  )
  use <- bool.guard(
    !active,
    Error("this person is unknown, disabled or has to sign in first"),
  )
  // The local user was the administrator before people of a company signed in,
  // and nobody can be the local user now.
  let store = rights.in_transaction(tx)
  use _ <- result.try(
    rights.remove_person(store, member: people.local_user.id, by: installation)
    |> result.map_error(string.inspect),
  )
  rights.first_administrator(store, person: person_id)
  |> result.replace(person_id <> " is the administrator.")
  |> result.map_error(fn(refusal) {
    case refusal {
      rights.AdministratorExists ->
        "there is an administrator already, and only they appoint others"
      _ -> string.inspect(refusal)
    }
  })
}

/// Access and roles go in one step or in none.
fn disable(db: pog.Connection, person_id: String) -> Result(String, String) {
  use tx <- storage.transaction(db, on_failure: string.inspect)
  use _ <- result.try(
    people.disable(people.in_transaction(tx), person_id:)
    |> result.map_error(person_refusal),
  )
  rights.remove_person(
    rights.in_transaction(tx),
    member: person_id,
    by: installation,
  )
  |> result.replace(person_id <> " is shut out and has no role any more.")
  |> result.map_error(string.inspect)
}

fn person_refusal(refusal: people.Refusal) -> String {
  case refusal {
    people.UnknownPerson -> "no such person"
    people.LocalUser -> "the local user cannot be shut out"
    people.TryAgain(detail:) -> "no answer: " <> detail
    _ -> string.inspect(refusal)
  }
}
