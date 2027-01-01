//// What a word of the sign-in provider tells the copy of the company directory:
//// who one of its people is, and that they may be due a check.

import audit
import directory
import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/company.{type Company, type Scim}
import hub/directory_sync.{type Stop, Copy, Database, People}
import hub/stored_directory
import people
import pog
import storage
import wisp

/// How the settings of the directory are read. `None` when it is off.
pub type Current =
  fn(pog.Connection) -> Result(Option(Scim), storage.Failure)

/// The provider of the company. With a claim of its own for the directory or a
/// list of groups, each word of the provider about a person tells the copy who
/// they are. An administrator may change both at any time.
pub fn provider(
  database: pog.Connection,
  company: Option(Company),
) -> Option(people.Provider) {
  use company <- option.map(company)
  let current = stored_directory.current(
    _,
    company.scim,
    Some(company.settings.issuer),
  )
  use claims, subject <- people.observed_provider(company.settings)
  seen(database, current, claims, subject)
}

/// The provider vouches for `subject` with these claims. Nearly always that is no
/// news. Only for news it waits for the lock of the directory.
pub fn seen(
  database: pog.Connection,
  current: Current,
  claims: fn(String) -> Option(String),
  subject: String,
) -> Result(Nil, people.Unrecorded) {
  let done = {
    use scim <- with_word(database, current)
    use news <- result.try(is_news(database, scim, claims, subject))
    use <- bool.guard(!news, Ok([]))
    use transaction <- storage.transaction(database, on_failure: Database)
    let copy = directory.postgres(transaction)
    use Nil <- result.try(directory.lock(copy) |> result.map_error(Copy))
    // Whoever had the lock may have changed the settings.
    use scim <- with_word(transaction, current)
    use learnt <- result.try(case claims(scim.claim) {
      Some(lookup) ->
        directory.learn_subject(copy, lookup:, subject:)
        |> result.map_error(Copy)
      None -> Ok(None)
    })
    case learnt {
      Some(directory.Learnt(user:, before:)) ->
        directory_sync.follow(transaction, scim, [user], released: before)
      None -> recheck(transaction, scim, subject)
    }
  }
  case done {
    Ok(shut) -> Ok(list.each(shut, directory_sync.forget_keys(database, _)))
    Error(stop) -> {
      wisp.log_error("directory: " <> string.inspect(stop))
      Error(people.Unrecorded)
    }
  }
}

/// With the claim `sub` and no list of groups the directory needs no word of the
/// provider.
fn with_word(
  database: pog.Connection,
  current: Current,
  work: fn(Scim) -> Result(List(String), Stop),
) -> Result(List(String), Stop) {
  use scim <- result.try(current(database) |> result.map_error(Database))
  case scim {
    Some(scim) if scim.claim != "sub" || scim.allowed != [] -> work(scim)
    Some(_) | None -> Ok([])
  }
}

fn is_news(
  database: pog.Connection,
  scim: Scim,
  claims: fn(String) -> Option(String),
  subject: String,
) -> Result(Bool, Stop) {
  let copy = directory.postgres(database)
  use learns <- result.try(case claims(scim.claim) {
    Some(lookup) ->
      directory.is_news(copy, lookup:, subject:) |> result.map_error(Copy)
    None -> Ok(False)
  })
  use <- bool.guard(learns || scim.allowed == [], Ok(learns))
  use held <- result.try(holds(database, scim, subject))
  case held {
    Held(user) ->
      directory_sync.behind(database, scim, [user])
      |> result.map(fn(users) { users != [] })
    NotHeld(person) -> Ok(person != None)
  }
}

/// Whom a word of the provider is about, with a list of groups.
type Holding {
  Held(directory.User)
  /// Their id while they are let in.
  NotHeld(person_id: Option(String))
}

fn holds(
  database: pog.Connection,
  scim: Scim,
  subject: String,
) -> Result(Holding, Stop) {
  use user <- result.try(
    directory.signing_in(directory.postgres(database), subject:)
    |> result.map_error(Copy),
  )
  use <- option.lazy_unwrap(option.map(user, fn(user) { Ok(Held(user)) }))
  use found <- result.map(
    people.find_expected(database, issuer: scim.issuer, subjects: [subject])
    |> result.map_error(People),
  )
  case found {
    [#(_, people.Expected(person_id:, admission: people.LetIn))] ->
      NotHeld(Some(person_id))
    _ -> NotHeld(None)
  }
}

/// With a list of groups, what the directory says about this person now: one whom
/// it does not hold waits. The caller holds the lock of the directory.
pub fn recheck(
  transaction: pog.Connection,
  scim: Scim,
  subject: String,
) -> Result(List(String), Stop) {
  use <- bool.guard(scim.allowed == [], Ok([]))
  use held <- result.try(holds(transaction, scim, subject))
  case held {
    Held(user) ->
      directory_sync.follow(transaction, scim, [user], released: None)
    NotHeld(None) -> Ok([])
    NotHeld(Some(person_id)) ->
      people.set_aside(
        people.in_transaction(transaction),
        person_id:,
        by: audit.Installation,
      )
      |> result.replace([])
      |> result.map_error(People)
  }
}
