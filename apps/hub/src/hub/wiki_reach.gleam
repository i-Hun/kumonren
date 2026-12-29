//// Which wikis a reader may see. The API and the tools of a turn ask
//// here, so that both answer the same.

import gleam/bool
import gleam/list
import gleam/result
import gleam/string
import hub/context.{type Context, Context}
import people
import pog
import rights
import storage
import wiki

/// The switch of the whole installation. No scope of `rights` has this name.
pub const installation = "installation"

/// Nobody knows now what the person may see.
pub type Unread {
  RightsUnread(rights.Refusal)
  WikiUnread(wiki.Refusal)
}

pub fn personal(person: String) -> String {
  "personal/" <> person
}

/// Resolve scopes, contributors, author names and content on the same
/// connection. Only the database-backed readers belong inside this callback.
pub fn snapshot(
  context: Context,
  read: fn(Context) -> a,
) -> Result(a, storage.Failure) {
  use tx <- storage.snapshot(context.database)
  read(Context(..context, database: tx, people: people.in_transaction(tx)))
}

pub fn installed(context: Context) -> Result(Bool, Unread) {
  wiki.enabled(context.database, [installation])
  |> result.map(fn(on) { on != [] })
  |> result.map_error(WikiUnread)
}

/// The team scopes in which the person may work.
pub fn teams(context: Context, person: String) -> Result(List(String), Unread) {
  rights.scopes(rights.postgres(context.database), person:, action: rights.Use)
  |> result.map(list.filter(_, string.starts_with(_, "team/")))
  |> result.map_error(RightsUnread)
}

/// Those of `scopes` whose wiki is on; none with the installation switch off.
pub fn on(
  context: Context,
  scopes: List(String),
) -> Result(List(String), Unread) {
  use installed <- result.try(installed(context))
  use <- bool.guard(!installed, Ok([]))
  wiki.enabled(context.database, scopes) |> result.map_error(WikiUnread)
}

/// A link is not a grant. Check the contributor in the reader's snapshot.
pub fn contributor(
  db: pog.Connection,
  person: String,
  team: String,
) -> Result(Bool, storage.Failure) {
  let store = rights.in_transaction(db)
  let checked = rights.check(store, person:, action: rights.Write, scope: team)
  use allowed <- result.try(permitted(checked))
  use <- bool.guard(!allowed || person == people.local_user.id, Ok(allowed))
  people.is_active(people.in_transaction(db), person)
  |> result.replace_error(storage.Unavailable)
}

/// Only for a transaction admitting paid work or changing the wiki.
pub fn authorize(
  person: String,
  action: rights.Action,
  transaction: pog.Connection,
  scope: String,
) -> Result(Bool, storage.Failure) {
  use active <- result.try(case person == people.local_user.id {
    True -> Ok(True)
    False ->
      people.lock_active(transaction, person_id: person)
      |> result.replace_error(storage.Unavailable)
  })
  use <- bool.guard(!active, Ok(False))
  permitted(rights.check_locked(transaction, person:, action:, scope:))
}

fn permitted(
  checked: Result(Nil, rights.Refusal),
) -> Result(Bool, storage.Failure) {
  case checked {
    Ok(Nil) -> Ok(True)
    Error(rights.NotFound) | Error(rights.Denied) -> Ok(False)
    Error(rights.TryAgain) -> Error(storage.Unavailable)
    Error(rights.Failed(detail)) -> Error(storage.Defect(detail))
    Error(rights.Invalid(_))
    | Error(rights.TeamExists)
    | Error(rights.RoleChanged)
    | Error(rights.LastAdministrator)
    | Error(rights.AdministratorExists) ->
      Error(storage.Defect("invalid wiki membership check"))
  }
}

pub fn detail(unread: Unread) -> String {
  "wiki: " <> string.inspect(unread)
}
