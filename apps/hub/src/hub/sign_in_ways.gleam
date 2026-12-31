//// Where a person can sign in: at the provider of the environment, which has no
//// name here, or at one that an administrator keeps in the web UI.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None}
import gleam/result
import gleam/string
import gleam/uri
import hub/company.{type Scim}
import hub/context.{type Context}
import hub/first_administrator
import hub/scim_setting
import hub/stored_directory
import hub/stored_providers
import people
import people_background
import pog
import sign_in_providers.{type Stored}
import storage

pub const app_path = "/login/company?to=app"

/// The same for a program in a terminal.
pub const terminal_path = "/login/terminal"

pub type Way {
  Way(
    /// Empty for the provider of the environment.
    name: String,
    provider: people.Provider,
    /// Whom it lets in without an approval.
    door: people.Door,
  )
}

/// The settings of the company directory as they hold now.
pub fn directory(context: Context) -> Result(Option(Scim), storage.Failure) {
  let issuer = option.map(context.company, sign_in_providers.issuer)
  stored_directory.current(context.database, context.scim, issuer)
}

/// The way of this name, or a refusal when it is not there or is off.
pub fn named(
  context: Context,
  first: people.Provider,
  name: String,
) -> Result(Way, people.Refusal) {
  use scim <- result.try(directory(context) |> result.map_error(refused))
  case name {
    "" -> Ok(Way("", first, scim_setting.door(context.door, scim)))
    _ -> {
      let off = people.ProviderRefused("no such provider is on")
      use stored <- result.try(others(context, first))
      use found <- result.try(
        list.find(stored, fn(one) { one.name == name })
        |> result.replace_error(off),
      )
      use provider <- result.try(sign_in_providers.of_issuer(
        first,
        found.issuer,
      ))
      use provider <- result.map(option.to_result(provider, off))
      // The first administrator is somebody at the provider of the environment.
      // The same subject or address elsewhere is another person.
      let door = case found.admits_everybody {
        True -> people.Everybody(first_administrator: None)
        False -> people.ApprovedOnly(first_administrator: None)
      }
      Way(name, provider, scim_setting.door(door, scim))
    }
  }
}

/// Those beside the provider of the environment.
pub fn others(
  context: Context,
  first: people.Provider,
) -> Result(List(Stored), people.Refusal) {
  stored_providers.enabled(context.database, first)
  |> result.map_error(refused)
}

pub fn app_path_of(name: String) -> String {
  app_path <> "&provider=" <> uri.percent_encode(name)
}

pub fn terminal_path_of(name: String) -> String {
  terminal_path <> "?provider=" <> uri.percent_encode(name)
}

/// Starts the session after the provider has answered. Whoever turns a provider
/// off waits for this or comes first, so nobody comes in at one that is off.
pub fn open(
  way: Way,
  database: pog.Connection,
  store: people.Store,
  named: Option(people.FirstAdministrator),
  start: people.OpenCompanySession,
) -> Result(people.SignedIn, people.Refusal) {
  use <- bool.lazy_guard(way.name == "", fn() {
    first_administrator.at_sign_in(database, store, named, start)
  })
  use store <- while_on(database, sign_in_providers.issuer(way.provider))
  start(store, False)
}

/// The same for the background grant of somebody of this issuer.
pub fn keep_grant(
  context: Context,
  first: people.Provider,
  issuer: String,
  keep: people_background.KeepGrant,
) -> Result(Nil, people.Refusal) {
  use <- bool.lazy_guard(issuer == sign_in_providers.issuer(first), fn() {
    keep(context.people)
  })
  while_on(context.database, issuer, keep)
}

fn while_on(
  database: pog.Connection,
  issuer: String,
  work: fn(people.Store) -> Result(value, people.Refusal),
) -> Result(value, people.Refusal) {
  // The answer is no error of the transaction: who has to wait is written.
  result.flatten({
    use transaction <- storage.transaction(database, on_failure: refused)
    use on <- result.map(
      sign_in_providers.hold(transaction, issuer) |> result.map_error(refused),
    )
    case on {
      True -> work(people.in_transaction(transaction))
      False -> Error(people.ProviderRefused("the provider was turned off"))
    }
  })
}

fn refused(failure: storage.Failure) -> people.Refusal {
  case failure {
    storage.Unavailable -> people.TryAgain("database")
    storage.Constraint(_) | storage.Defect(_) ->
      people.Failed(string.inspect(failure))
  }
}
