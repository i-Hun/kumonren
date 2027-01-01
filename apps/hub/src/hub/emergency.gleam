//// The emergency account of a company: a way in while its provider does not
//// answer, or while no administrator can sign in there. It is the local user,
//// who has no rights in a company. The command `emergency on` makes them an
//// administrator, `emergency off` ends that, and so does the next sign-in of
//// another administrator. Whether it is on is the role that the command gave, so
//// it stands in the record of the roles and in the action log.

import gleam/bool
import gleam/function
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
import wisp

/// Who is written in the record of the rights.
const installation = "installation"

/// Who is written as the author of the role that `emergency on` gives. Only
/// that role opens the account: an administrator left over from before the
/// company sign-in does not.
const emergency_author = "emergency"

/// Why the account was not switched.
pub type Failure {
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
      use left <- result.map(case found {
        Some(_) -> Ok(None)
        None -> begin(database)
      })
      "Emergency access is on. Open /app/?signin=emergency and sign in with KUMONREN_TOKEN. It ends with `emergency off`, or when an administrator signs in with the company."
      <> untidied(left)
    }
    False ->
      end(database)
      |> result.map(fn(left) { "Emergency access is off." <> untidied(left) })
  }
}

fn untidied(left: Option(String)) -> String {
  case left {
    None -> ""
    Some(detail) ->
      "\nRows of old sessions were not deleted, and they open nothing: "
      <> detail
  }
}

/// What the time before left is ended first, so that no old session and no old
/// role counts.
fn begin(database: pog.Connection) -> Result(Option(String), Failure) {
  use left <- result.try(end(database))
  rights.emergency_administrator(
    rights.postgres(database),
    person: people.local_user.id,
  )
  |> result.replace(left)
  |> result.map_error(Rights)
}

/// Two steps with two outcomes. Retiring takes the role away, and with it goes
/// the grant and every session that began under it: when that fails, the account
/// is as it was. Tidying then deletes the rows of those sessions: when that
/// fails, the account is off all the same and `Some(detail)` says why they stay.
fn end(database: pog.Connection) -> Result(Option(String), Failure) {
  use Nil <- result.map(
    retire(rights.postgres(database)) |> result.map_error(Rights),
  )
  tidy(database)
}

fn retire(store: rights.Store) -> Result(Nil, rights.Refusal) {
  rights.remove_person(store, member: people.local_user.id, by: installation)
  |> result.replace(Nil)
}

/// Deletes the rows that no grant opens. Those of a grant given meanwhile stay.
pub fn tidy(database: pog.Connection) -> Option(String) {
  let deleted =
    locked(database, function.identity, fn(transaction) {
      use current <- result.try(grant(transaction))
      person_sessions.end_others(
        transaction,
        people.local_user.id,
        current: option.unwrap(current, 0),
      )
      |> result.map_error(fn(failure) { rights.Failed(failure.detail) })
    })
  case deleted {
    Ok(Nil) -> None
    Error(refusal) -> {
      let detail = string.inspect(refusal)
      wisp.log_warning("emergency sessions not deleted: " <> detail)
      Some(detail)
    }
  }
}

/// One transaction under the company lock, for work that touches nobody but the
/// local user; an `Error` commits nothing.
fn locked(
  database: pog.Connection,
  failed: fn(rights.Refusal) -> error,
  work: fn(pog.Connection) -> Result(a, error),
) -> Result(a, error) {
  let lost = failed(rights.TryAgain)
  use transaction <- storage.transaction(database, on_failure: fn(_) { lost })
  let local = people.lock_active(transaction, people.local_user.id)
  use _ <- result.try(result.replace_error(local, lost))
  use Nil <- result.try(hold_roles(transaction) |> result.map_error(failed))
  work(transaction)
}

/// Every change of a role holds the company lock, so no grant is given or taken
/// until this transaction ends. Lock a person before, as whoever shuts one out.
fn hold_roles(transaction: pog.Connection) -> Result(Nil, rights.Refusal) {
  let person = people.local_user.id
  let scope = "personal/" <> person
  rights.check_locked(transaction, person:, action: rights.Use, scope:)
}

/// Roles from before the company sign-in go, in teams too. Under a grant of
/// `emergency on` the local user keeps what they hold.
pub fn withdraw_left_over(
  database: pog.Connection,
) -> Result(Nil, rights.Refusal) {
  let local = people.local_user.id
  use found <- result.try(grant(database))
  use <- bool.guard(found != None, Ok(Nil))
  let store = rights.postgres(database)
  use scopes <- result.try(rights.scopes(
    store,
    person: local,
    action: rights.Write,
  ))
  // An auditor writes nowhere and still reads how the company is managed.
  use review <- result.try(rights.review(store, person: local))
  use <- bool.guard(
    scopes == ["personal/" <> local] && !review.company,
    Ok(Nil),
  )
  withdraw_ungranted(database)
}

/// `emergency on` may commit after the look above, so the grant is asked again
/// under the company lock.
fn withdraw_ungranted(database: pog.Connection) -> Result(Nil, rights.Refusal) {
  use transaction <- locked(database, function.identity)
  use found <- result.try(grant(transaction))
  use <- bool.guard(found != None, Ok(Nil))
  retire(rights.in_transaction(transaction))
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

/// Who vouches for the session of a browser. Nobody does for the local user: at
/// the hub of a company theirs holds only under the grant that it began with,
/// asked at every request, and without a company such a session is none at all.
pub fn provider(
  context: Context,
  emergency emergency: Bool,
  cookie cookie: String,
) -> Result(Option(people.Provider), people.Refusal) {
  // With a company, a session of another issuer is over by itself.
  use <- bool.guard(!emergency && context.company != None, Ok(context.company))
  use grant <- result.try(case emergency {
    False -> Ok(0)
    True ->
      granted(context)
      |> result.try(option.to_result(_, people.NotSignedIn))
  })
  case person_sessions.began_under(context.database, cookie:, grant:) {
    Ok(True) -> Ok(None)
    Ok(False) -> Error(people.NotSignedIn)
    Error(person_sessions.NotStored(detail)) -> Error(people.TryAgain(detail))
    Error(person_sessions.Broken(detail)) -> Error(people.Failed(detail))
  }
}

/// A session of the local user at the hub of a company, or `None` while the
/// account is off. Under the company lock the grant is read, the session made
/// and bound to it, all or nothing: what is answered for is stored, and
/// `emergency off` comes wholly before or wholly after.
pub fn sign_in(
  context: Context,
) -> Result(Option(people.SignedIn), people.Refusal) {
  use transaction <- locked(context.database, as_refusal)
  use found <- result.try(grant(transaction) |> result.map_error(as_refusal))
  case found {
    None -> Ok(None)
    Some(grant) -> {
      use signed <- result.try(
        people.sign_in_local(people.in_transaction(transaction)),
      )
      use Nil <- result.map(
        person_sessions.bind(transaction, cookie: signed.cookie, grant:)
        |> result.map_error(fn(failure) {
          people.TryAgain("session not bound: " <> failure.detail)
        }),
      )
      Some(signed)
    }
  }
}

/// A sign-in with the company and, when an administrator makes it, the end of
/// the emergency. A sign-in that cannot end it does not count: it has no session,
/// and while the account is on, no record either.
pub fn company_sign_in(
  database: pog.Connection,
  store: people.Store,
  sign_in: fn(pog.Connection, people.Store) ->
    Result(people.SignedIn, people.Refusal),
) -> Result(people.SignedIn, people.Refusal) {
  // When that cannot be read, what follows fails by itself.
  case result.unwrap(grant(database), None) {
    Some(_) -> ending_the_emergency(database, sign_in)
    None -> {
      // Roles of the local user from before go with an administrator too.
      use signed <- result.try(sign_in(database, store))
      case retired_by(rights.postgres(database), signed.person.id) {
        Ok(ended) -> {
          tidy_after(database, ended)
          Ok(signed)
        }
        Error(refusal) -> {
          // Nobody gets the cookie of a refused sign-in, so a row that this
          // cannot delete opens nothing.
          let _ = people.sign_out(store, cookie: signed.cookie)
          Error(refusal)
        }
      }
    }
  }
}

/// One transaction: the sign-in and the end of the account, or neither. A
/// decision not to let somebody in keeps its record.
fn ending_the_emergency(
  database: pog.Connection,
  sign_in: fn(pog.Connection, people.Store) ->
    Result(people.SignedIn, people.Refusal),
) -> Result(people.SignedIn, people.Refusal) {
  use #(answer, ended) <- result.try({
    let lost = as_refusal(rights.TryAgain)
    use transaction <- storage.transaction(database, on_failure: fn(_) { lost })
    case sign_in(transaction, people.in_transaction(transaction)) {
      // Nothing was decided: nothing of this attempt stays.
      Error(people.TryAgain(_) as failure)
      | Error(people.Failed(_) as failure) -> Error(failure)
      Error(people.NotSignedIn as refusal)
      | Error(people.AttemptRefused as refusal)
      | Error(people.ProviderRefused(..) as refusal)
      | Error(people.PersonDisabled as refusal)
      | Error(people.AwaitingApproval as refusal)
      | Error(people.UnknownPerson as refusal)
      | Error(people.LocalUser as refusal) -> Ok(#(Error(refusal), False))
      Ok(signed) -> {
        let held = hold_roles(transaction) |> result.map_error(as_refusal)
        use Nil <- result.try(held)
        retired_by(rights.in_transaction(transaction), signed.person.id)
        |> result.map(fn(ended) { #(Ok(signed), ended) })
      }
    }
  })
  tidy_after(database, ended)
  answer
}

/// Only now is the role gone for good. A row that stays opens nothing.
fn tidy_after(database: pog.Connection, ended: Bool) -> Nil {
  let _ = case ended {
    True -> tidy(database)
    False -> None
  }
  Nil
}

/// Whether the sign-in of this person ended the emergency.
fn retired_by(
  store: rights.Store,
  person_id: String,
) -> Result(Bool, people.Refusal) {
  let failed = fn(refusal) {
    people.TryAgain("emergency not ended: " <> string.inspect(refusal))
  }
  use administrator <- result.try(
    person_answers.is_administrator(store, person_id)
    |> result.map_error(failed),
  )
  use <- bool.guard(!administrator, Ok(False))
  retire(store) |> result.replace(True) |> result.map_error(failed)
}
