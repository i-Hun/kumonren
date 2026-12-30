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
import storage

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
      use found <- result.try(grant(database) |> result.map_error(Rights))
      use Nil <- result.map(case found {
        Some(_) -> Ok(Nil)
        None -> begin(database)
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

/// Taking the role away retires the grant, and with it every session that
/// began under it, also one that is still being made. A later grant is another.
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

/// Roles from before the company sign-in go, in teams too. Under a grant of
/// `emergency on` the local user keeps what they hold.
pub fn withdraw_left_over(
  database: pog.Connection,
) -> Result(Nil, rights.Refusal) {
  let local = people.local_user.id
  use found <- result.try(grant(database))
  use <- bool.guard(found != None, Ok(Nil))
  use scopes <- result.try(rights.scopes(
    rights.postgres(database),
    person: local,
    action: rights.Write,
  ))
  use <- bool.guard(scopes == ["personal/" <> local], Ok(Nil))
  withdraw_ungranted(database)
}

/// `emergency on` may commit after the look above, so the grant is asked again
/// under the company lock, which every change of a role holds.
fn withdraw_ungranted(database: pog.Connection) -> Result(Nil, rights.Refusal) {
  let local = people.local_user.id
  use transaction <- storage.transaction(database, on_failure: fn(_) {
    rights.TryAgain
  })
  use Nil <- result.try(rights.check_locked(
    transaction,
    person: local,
    action: rights.Use,
    scope: "personal/" <> local,
  ))
  use found <- result.try(grant(transaction))
  use <- bool.guard(found != None, Ok(Nil))
  rights.remove_person(
    rights.in_transaction(transaction),
    member: local,
    by: installation,
  )
}

/// The number of the change by which `emergency on` gave the local user the
/// role that they have now. No two grants have the same one.
pub fn grant(database: pog.Connection) -> Result(Option(Int), rights.Refusal) {
  let local = people.local_user.id
  let changes =
    rights.list_roles(
      rights.postgres(database),
      scope: "company",
      person: local,
    )
  case changes {
    Ok(changes) ->
      Ok(
        case
          list.filter(changes, fn(change) { change.member == local })
          |> list.last
        {
          Ok(change) ->
            case
              change.role == Some(rights.Lead)
              && change.changed_by == emergency_author
            {
              True -> Some(change.number)
              False -> None
            }
          Error(Nil) -> None
        },
      )
    // They have no right to see the roles, so none was given them.
    Error(rights.Denied) -> Ok(None)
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
  granted(context) |> result.map(fn(found) { found != None })
}

/// `grant` for a request.
pub fn granted(context: Context) -> Result(Option(Int), people.Refusal) {
  grant(context.database) |> result.map_error(as_refusal)
}

/// Before the token or a key lets the local user in at the hub of a company,
/// what they held from before the company sign-in goes. So nothing inherited
/// counts from the first request on, whatever the hub did at its start.
pub fn before_admission(
  context: Context,
  person_id: String,
) -> Result(Nil, people.Refusal) {
  let local = people.local_user.id
  use <- bool.guard(context.company == None || person_id != local, Ok(Nil))
  withdraw_left_over(context.database) |> result.map_error(as_refusal)
}

fn as_refusal(refusal: rights.Refusal) -> people.Refusal {
  case refusal == rights.TryAgain {
    True -> people.TryAgain("rights")
    False -> people.Failed("rights: " <> string.inspect(refusal))
  }
}

/// Who vouches for the session of a browser. Nobody does for the local user, so
/// at the hub of a company their session holds only under the grant that it
/// began with: it is asked at every request.
pub fn provider(
  context: Context,
  emergency emergency: Bool,
  cookie cookie: String,
) -> Result(Option(people.Provider), people.Refusal) {
  use <- bool.guard(!emergency, Ok(context.company))
  use found <- result.try(granted(context))
  case found {
    None -> Error(people.NotSignedIn)
    Some(grant) ->
      case person_sessions.began_under(context.database, cookie:, grant:) {
        Ok(True) -> Ok(None)
        Ok(False) -> Error(people.NotSignedIn)
        Error(failure) -> Error(people.TryAgain(failure.detail))
      }
  }
}

/// An administrator has signed in with the company, so the emergency is over.
/// The sign-in counts only when it is: a failure is told to them.
pub fn end_after_sign_in(
  database: pog.Connection,
  person_id: String,
) -> Result(Nil, Failure) {
  use administrator <- result.try(
    person_answers.is_administrator(rights.postgres(database), person_id)
    |> result.map_error(Rights),
  )
  use <- bool.guard(!administrator, Ok(Nil))
  end(database)
}
