//// Sharing on a real PostgreSQL. `DATABASE_URL` must point at a disposable
//// database with every migration applied.

import gleam/list
import pog
import registry
import skill_erasure
import skill_hub
import skill_hub/database
import skill_hub/database/sql

fn change(
  store: skill_hub.Store,
  scope: String,
  with: String,
  grant: skill_hub.Grant,
  seen: Int,
  person: String,
) -> Result(registry.Outcome, skill_hub.Refusal) {
  skill_hub.change_access(
    store,
    scopes: [scope],
    scope:,
    name: "month-report",
    with:,
    grant:,
    seen:,
    person:,
  )
}

/// The access as given and person, by scope and number.
fn changes(
  store: skill_hub.Store,
  scope: String,
) -> List(#(skill_hub.Grant, String)) {
  let assert Ok(changes) =
    skill_hub.list_access(store, scopes: [scope], scope:, name: "month-report")
  list.map(changes, fn(change) { #(change.grant, change.changed_by) })
}

fn found(store: skill_hub.Store, scope: String) -> List(String) {
  let assert Ok(found) =
    skill_hub.find_skills(
      store,
      scopes: [scope],
      label: "production",
      words: "month report",
    )
  list.map(found, fn(skill) { skill.scope })
}

fn absent() -> Result(a, skill_hub.Refusal) {
  Error(skill_hub.Refused(registry.NotFound))
}

pub fn a_team_uses_a_skill_while_it_is_shared_test() -> Nil {
  use database <- database.with_db
  let store = skill_hub.postgres(database)
  let owner = database.fresh()
  let other = database.fresh()
  database.in_use(database, owner)
  assert found(store, owner) == [owner]
  assert #(database.read(store, [other], owner), found(store, other))
    == #(absent(), [])

  assert change(store, owner, other, skill_hub.given, 0, "ann")
    == Ok(registry.Done)
  assert database.read(store, [other], owner)
    == database.read(store, [owner], owner)
  assert found(store, other) == [owner]
  // A third team still sees nothing.
  let third = database.fresh()
  assert #(database.read(store, [third], owner), found(store, third))
    == #(absent(), [])

  assert change(store, owner, other, skill_hub.not_given, 1, "bob")
    == Ok(registry.Done)
  assert #(database.read(store, [other], owner), found(store, other))
    == #(absent(), [])
  assert found(store, owner) == [owner]
  assert changes(store, owner)
    == [#(skill_hub.given, "ann"), #(skill_hub.not_given, "bob")]
  assert change(store, owner, other, skill_hub.given, 2, "ann")
    == Ok(registry.Done)
}

pub fn a_shared_skill_shows_only_what_is_in_use_test() -> Nil {
  use database <- database.with_db
  let store = skill_hub.postgres(database)
  let owner = database.fresh()
  let other = database.fresh()
  database.in_use(database, owner)
  let assert Ok(_) = change(store, owner, other, skill_hub.given, 0, "ann")
  assert skill_hub.inspect(
      store,
      scopes: [other],
      scope: owner,
      name: "month-report",
      version: 1,
    )
    == absent()
  assert skill_hub.list_access(
      store,
      scopes: [other],
      scope: owner,
      name: "month-report",
    )
    == absent()
  // Nor can the other team pass it on.
  assert skill_hub.change_access(
      store,
      scopes: [other],
      scope: owner,
      name: "month-report",
      with: database.fresh(),
      grant: skill_hub.given,
      seen: 0,
      person: "eve",
    )
    == absent()
  assert changes(store, owner) == [#(skill_hub.given, "ann")]
}

pub fn equal_changes_at_once_are_one_test() -> Nil {
  use database <- database.with_db
  let store = skill_hub.postgres(database)
  let owner = database.fresh()
  let other = database.fresh()
  database.in_use(database, owner)
  let answers =
    database.at_once(list.repeat(
      fn() { change(store, owner, other, skill_hub.given, 0, "ann") },
      20,
    ))
  assert list.count(answers, fn(answer) { answer == Ok(registry.Done) }) == 1
  assert list.count(answers, fn(answer) { answer == Ok(registry.Repeated) })
    == 19
  assert changes(store, owner) == [#(skill_hub.given, "ann")]
}

pub fn of_two_people_at_once_one_changes_the_access_test() -> Nil {
  use database <- database.with_db
  let store = skill_hub.postgres(database)
  let owner = database.fresh()
  let other = database.fresh()
  database.in_use(database, owner)
  let assert Ok(_) = change(store, owner, other, skill_hub.given, 0, "ann")
  let answers =
    database.at_once([
      fn() { change(store, owner, other, skill_hub.not_given, 1, "ann") },
      fn() { change(store, owner, other, skill_hub.not_given, 1, "bob") },
    ])
  let last = case answers {
    [Ok(registry.Done), Error(skill_hub.AccessChanged)] -> "ann"
    [Error(skill_hub.AccessChanged), Ok(registry.Done)] -> "bob"
    _ -> ""
  }
  assert changes(store, owner)
    == [#(skill_hub.given, "ann"), #(skill_hub.not_given, last)]
}

pub fn the_record_of_changes_is_append_only_test() -> Nil {
  use database <- database.with_db
  let store = skill_hub.postgres(database)
  let owner = database.fresh()
  database.in_use(database, owner)
  let assert Ok(_) =
    change(store, owner, database.fresh(), skill_hub.given, 0, "ann")
  let assert Error(pog.PostgresqlError(..)) = sql.change_access(database, owner)
  assert changes(store, owner) == [#(skill_hub.given, "ann")]
  // Only erasure takes the record of a scope away.
  let assert Ok([]) = skill_erasure.scope(database, owner)
  assert changes(store, owner) == []
}
