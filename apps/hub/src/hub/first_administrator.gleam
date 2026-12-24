//// The first administrator of a company, named by the installation: by a command
//// or by a setting when they sign in (ADR-0054). One transaction, so a refusal
//// changes nothing.

import gleam/bool
import gleam/result
import people
import pog
import rights
import storage

/// Who is written in the record of the rights.
const installation = "installation"

pub type Refusal {
  /// Unknown, waiting, disabled or has to sign in first.
  NotActive
  /// Only they appoint others. Whoever is the administrator stays it and gets
  /// `Ok`.
  AdministratorExists
  People(people.Refusal)
  Rights(rights.Refusal)
  Database(storage.Failure)
}

pub fn appoint(db: pog.Connection, person_id: String) -> Result(Nil, Refusal) {
  use tx <- storage.transaction(db, on_failure: Database)
  use active <- result.try(
    people.is_active(people.in_transaction(tx), person_id:)
    |> result.map_error(People),
  )
  use <- bool.guard(!active, Error(NotActive))
  // The local user was the administrator before people of a company signed in,
  // and nobody can be the local user now.
  let store = rights.in_transaction(tx)
  use _ <- result.try(
    rights.remove_person(store, member: people.local_user.id, by: installation)
    |> result.map_error(Rights),
  )
  rights.first_administrator(store, person: person_id)
  |> result.replace(Nil)
  |> result.map_error(fn(refusal) {
    case refusal {
      rights.AdministratorExists -> AdministratorExists
      rights.Invalid(_)
      | rights.NotFound
      | rights.Denied
      | rights.TeamExists
      | rights.RoleChanged
      | rights.LastAdministrator
      | rights.TryAgain
      | rights.Failed(_) -> Rights(refusal)
    }
  })
}
