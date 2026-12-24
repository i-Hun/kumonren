//// The first administrator of a company, named by the installation: by a command
//// or by a setting when they sign in (ADR-0054). One transaction, so a refusal
//// changes nothing.

import gleam/result
import gleam/string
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
  /// The database did not answer. The same call may be sent again.
  NoAnswer(detail: String)
  Defect(detail: String)
}

/// The person is checked last. The change holds the lock that `disable` needs to
/// take roles away, so whoever is shut out meanwhile is seen here or loses the
/// role afterwards.
pub fn appoint(db: pog.Connection, person_id: String) -> Result(Nil, Refusal) {
  use tx <- storage.transaction(db, on_failure: from_database)
  // The local user was the administrator before people of a company signed in,
  // and nobody can be the local user now.
  let store = rights.in_transaction(tx)
  use _ <- result.try(
    rights.remove_person(store, member: people.local_user.id, by: installation)
    |> result.map_error(from_rights),
  )
  use _ <- result.try(
    rights.first_administrator(store, person: person_id)
    |> result.map_error(from_rights),
  )
  use active <- result.try(
    people.is_active(people.in_transaction(tx), person_id:)
    |> result.map_error(from_people),
  )
  case active {
    True -> Ok(Nil)
    False -> Error(NotActive)
  }
}

fn from_database(failure: storage.Failure) -> Refusal {
  case failure {
    storage.Unavailable -> NoAnswer("database")
    storage.Constraint(_) | storage.Defect(_) -> Defect(string.inspect(failure))
  }
}

fn from_rights(refusal: rights.Refusal) -> Refusal {
  case refusal {
    rights.AdministratorExists -> AdministratorExists
    rights.TryAgain -> NoAnswer("rights")
    rights.Invalid(_)
    | rights.NotFound
    | rights.Denied
    | rights.TeamExists
    | rights.RoleChanged
    | rights.LastAdministrator
    | rights.Failed(_) -> Defect("rights: " <> string.inspect(refusal))
  }
}

fn from_people(refusal: people.Refusal) -> Refusal {
  case refusal {
    people.TryAgain(detail:) -> NoAnswer(detail)
    people.NotSignedIn
    | people.AttemptRefused
    | people.ProviderRefused(_)
    | people.PersonDisabled
    | people.AwaitingApproval
    | people.UnknownPerson
    | people.LocalUser
    | people.Failed(_) -> Defect("people: " <> string.inspect(refusal))
  }
}
