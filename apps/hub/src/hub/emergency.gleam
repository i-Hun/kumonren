//// The emergency account of a company: a way in while its provider does not
//// answer, or while no administrator can sign in there. It is the local user,
//// who has no rights in a company. The command `emergency on` makes them an
//// administrator, `emergency off` ends that, and so does the next sign-in of
//// another administrator. Whether it is on is the role that the command gave, so
//// it stands in the record of the roles and in the action log.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/company
import hub/config
import hub/context.{type Context}
import hub/person_answers
import people
import person_sessions
import pog
import rights
import wisp

/// Who is written in the record of the rights.
const installation = "installation"

/// Who is written as the author of the role that `emergency on` gives. Only
/// that role opens the account: an administrator left over from before the
/// company sign-in does not.
const emergency_author = "emergency"

/// Why the account was not switched.
pub type Failure {
  Sessions(detail: String)
  /// The hub has no company sign-in, so the local user is its only person.
  NoCompany
  Rights(rights.Refusal)
}

/// From the settings, not from who has signed in: the sign-in may never have
/// worked. Broken settings count as a company sign-in.
pub fn company_configured() -> Bool {
  config.command_setting(company.read) != Ok(None)
}

/// The text for the terminal.
pub fn switch(
  database: pog.Connection,
  on on: Bool,
  company company: Bool,
) -> Result(String, Failure) {
  // Without a company sign-in the local user is the administrator as they are,
  // and ending would take every role of theirs away, their teams too.
  use <- bool.guard(!company, Error(NoCompany))
  case on {
    True -> {
      use enabled <- result.try(enabled(database) |> result.map_error(Rights))
      use Nil <- result.map(case enabled {
        True -> Ok(Nil)
        False -> begin(database)
      })
      "Emergency access is on. Open /app/?signin=emergency and sign in with KUMONREN_TOKEN. It ends with `emergency off`, or when an administrator signs in with the company."
    }
    False -> end(database) |> result.replace("Emergency access is off.")
  }
}

/// What the time before left is ended first, so that no old session and no old
/// role counts.
fn begin(database: pog.Connection) -> Result(Nil, Failure) {
  use Nil <- result.try(end(database))
  rights.emergency_administrator(
    rights.postgres(database),
    person: people.local_user.id,
  )
  |> result.replace(Nil)
  |> result.map_error(Rights)
}

/// The role goes first: a sign-in that ran beside this sees it gone, and the
/// sessions that are there end for good.
fn end(database: pog.Connection) -> Result(Nil, Failure) {
  let local = people.local_user.id
  use _ <- result.try(
    rights.remove_person(
      rights.postgres(database),
      member: local,
      by: installation,
    )
    |> result.map_error(Rights),
  )
  person_sessions.end_all(database, local)
  |> result.map_error(fn(failure) { Sessions(failure.detail) })
}

/// An administrator from before the company sign-in loses their roles when the
/// hub of a company starts. One that `emergency on` gave stays.
pub fn withdraw_left_over(
  database: pog.Connection,
) -> Result(Nil, rights.Refusal) {
  let store = rights.postgres(database)
  let local = people.local_user.id
  use administrator <- result.try(person_answers.is_administrator(store, local))
  use enabled <- result.try(enabled(database))
  use <- bool.guard(!administrator || enabled, Ok(Nil))
  rights.remove_person(store, member: local, by: installation)
  |> result.replace(Nil)
}

/// Whether `emergency on` gave the local user the role that they have now.
fn enabled(database: pog.Connection) -> Result(Bool, rights.Refusal) {
  let local = people.local_user.id
  let changes =
    rights.list_roles(
      rights.postgres(database),
      scope: "company",
      person: local,
    )
  case changes {
    Ok(changes) -> {
      let last =
        list.filter(changes, fn(change) { change.member == local }) |> list.last
      Ok(case last {
        Ok(change) ->
          change.role == Some(rights.Lead)
          && change.changed_by == emergency_author
        Error(Nil) -> False
      })
    }
    // They have no right to see the roles, so none was given them.
    Error(rights.Denied) -> Ok(False)
    Error(rights.Invalid(_) as refusal)
    | Error(rights.NotFound as refusal)
    | Error(rights.TeamExists as refusal)
    | Error(rights.RoleChanged as refusal)
    | Error(rights.LastAdministrator as refusal)
    | Error(rights.AdministratorExists as refusal)
    | Error(rights.TryAgain as refusal)
    | Error(rights.Failed(_) as refusal) -> Error(refusal)
  }
}

pub fn failure_to_string(failure: Failure) -> String {
  case failure {
    NoCompany ->
      "no company sign-in is configured, and the local user stays the administrator"
    Rights(refusal) -> string.inspect(refusal)
    Sessions(detail) -> "sessions not ended: " <> detail
  }
}

/// Whether the local user may sign in at the hub of a company now.
pub fn is_on(context: Context) -> Result(Bool, people.Refusal) {
  enabled(context.database)
  |> result.map_error(fn(refusal) {
    case refusal == rights.TryAgain {
      True -> people.TryAgain("rights")
      False -> people.Failed("rights: " <> string.inspect(refusal))
    }
  })
}

/// Who vouches for the session of a browser. Nobody does for the local user, so
/// at the hub of a company their session holds only while the account is on: it
/// is asked at every request.
pub fn provider(
  context: Context,
  emergency emergency: Bool,
) -> Result(Option(people.Provider), people.Refusal) {
  use <- bool.guard(!emergency, Ok(context.company))
  use on <- result.try(is_on(context))
  case on {
    True -> Ok(None)
    False -> Error(people.NotSignedIn)
  }
}

/// An administrator has signed in with the company, so the emergency is over. A
/// failure does not keep them out: the account stays on, and the next sign-in
/// tries again.
pub fn end_after_sign_in(database: pog.Connection, person_id: String) -> Nil {
  let store = rights.postgres(database)
  let local = people.local_user.id
  let ended = {
    use on <- result.try(person_answers.is_administrator(store, local))
    use administrator <- result.try(person_answers.is_administrator(
      store,
      person_id,
    ))
    use <- bool.guard(!on || !administrator, Ok(Nil))
    use _ <- result.try(rights.remove_person(
      store,
      member: local,
      by: installation,
    ))
    case person_sessions.end_all(database, local) {
      Ok(Nil) -> Nil
      // The next `emergency on` ends them.
      Error(person_sessions.NotEnded(detail)) ->
        wisp.log_error("emergency sessions not ended: " <> detail)
    }
    Ok(Nil)
  }
  case ended {
    Ok(_) -> Nil
    Error(refusal) ->
      wisp.log_error("emergency not ended: " <> string.inspect(refusal))
  }
}
