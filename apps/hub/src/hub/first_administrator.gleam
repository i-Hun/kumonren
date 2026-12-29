//// The first administrator of a company, named by the installation: by a command
//// or by a setting when they sign in. One transaction, so a refusal
//// changes nothing.

import gleam/bool
import gleam/option.{Some}
import gleam/result
import gleam/string
import people
import pog
import rights
import storage
import wisp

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
pub fn appoint(
  database: pog.Connection,
  person_id: String,
) -> Result(Nil, Refusal) {
  use transaction <- storage.transaction(database, on_failure: from_database)
  // The local user was the administrator before people of a company signed in,
  // and nobody can be the local user now.
  let store = rights.in_transaction(transaction)
  use _ <- result.try(
    rights.remove_person(store, member: people.local_user.id, by: installation)
    |> result.map_error(from_rights),
  )
  use _ <- result.try(
    rights.first_administrator(store, person: person_id)
    |> result.map_error(from_rights),
  )
  use active <- result.try(
    people.is_active(people.in_transaction(transaction), person_id:)
    |> result.map_error(from_people),
  )
  case active {
    True -> Ok(Nil)
    False -> Error(NotActive)
  }
}

/// Appoints the person whom the installation names, at their sign-in: before it
/// nobody knows their id. Without a clear answer they get no session, so the next
/// sign-in tries again.
pub fn at_sign_in(
  database: pog.Connection,
  store: people.Store,
  door: people.Door,
  signed_in: people.SignedIn,
) -> Result(people.SignedIn, people.Refusal) {
  let person = signed_in.person
  use <- bool.guard(
    door.first_administrator != Some(person.subject),
    Ok(signed_in),
  )
  case appoint(database, person.id) {
    Ok(Nil) | Error(AdministratorExists) -> Ok(signed_in)
    Error(NotActive) ->
      without_session(store, signed_in, people.TryAgain, "not active")
    Error(NoAnswer(detail:)) ->
      without_session(store, signed_in, people.TryAgain, detail)
    Error(Defect(detail:)) ->
      without_session(store, signed_in, people.Failed, detail)
  }
}

fn without_session(
  store: people.Store,
  signed_in: people.SignedIn,
  refusal: fn(String) -> people.Refusal,
  detail: String,
) -> Result(people.SignedIn, people.Refusal) {
  case people.sign_out(store, cookie: signed_in.cookie) {
    Ok(Nil) -> Nil
    // Nobody gets its cookie, so it ends by itself.
    Error(refusal) ->
      wisp.log_error("session not ended: " <> string.inspect(refusal))
  }
  Error(refusal("first administrator: " <> detail))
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
