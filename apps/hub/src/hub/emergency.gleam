//// The emergency account of a company: a way in while its provider does not
//// answer, or while no administrator can sign in there. It is the local user,
//// who has no rights in a company. The command `emergency on` makes them an
//// administrator, `emergency off` ends that, and so does the next sign-in of
//// another administrator. Whether it is on is that role and nothing else, so
//// it stands in the record of the roles and in the action log.

import gleam/bool
import gleam/option.{type Option, None}
import gleam/result
import gleam/string
import hub/company
import hub/config
import hub/context.{type Context}
import hub/person_answers
import people
import pog
import rights
import wisp

/// Who is written in the record of the rights.
const installation = "installation"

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
  let store = rights.postgres(database)
  let local = people.local_user.id
  case on {
    True ->
      rights.emergency_administrator(store, person: local)
      |> result.replace(
        "Emergency access is on. Open /app/?signin=emergency and sign in with KUMONREN_TOKEN. It ends with `emergency off`, or when an administrator signs in with the company.",
      )
      |> result.map_error(Rights)
    // Ending takes every role of the local user away, their teams too, which
    // is right only where somebody else comes in through a company.
    False -> {
      use <- bool.guard(!company, Error(NoCompany))
      rights.remove_person(store, member: local, by: installation)
      |> result.replace("Emergency access is off.")
      |> result.map_error(Rights)
    }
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
  person_answers.is_administrator(
    rights.postgres(context.database),
    people.local_user.id,
  )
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
    rights.remove_person(store, member: local, by: installation)
  }
  case ended {
    Ok(Nil) -> Nil
    Error(refusal) ->
      wisp.log_error("emergency not ended: " <> string.inspect(refusal))
  }
}
