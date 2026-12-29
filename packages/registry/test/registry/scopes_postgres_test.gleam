//// A record outside of the caller's scopes against a record that does not
//// exist, through every function of the public entry.

import gleam/list
import gleam/option.{None, Some}
import registry
import registry/database

/// Every call that a stranger can make, as the text of its answer.
fn answers(
  store: registry.Store,
  scopes: List(String),
  record: registry.Record,
) -> List(Result(Nil, registry.Refusal)) {
  let save = fn(version, body, seen) {
    registry.save_draft(
      store,
      scopes:,
      record:,
      version:,
      body:,
      seen:,
      person: "eve",
    )
  }
  let change = fn(version, body, step) {
    registry.change_state(
      store,
      scopes:,
      record:,
      version:,
      sha256: database.digest(body),
      step:,
      person: "eve",
    )
  }
  let move = fn(seen) {
    registry.move_label(
      store,
      scopes:,
      record:,
      label: "production",
      version: 1,
      seen:,
      person: "eve",
    )
  }
  let read = registry.read_version(store, scopes:, record:, selector: _)
  let writes = [
    save(1, "a", None),
    save(2, "b", None),
    save(2, "c", Some(database.digest("b"))),
    save(3, "c", None),
    change(1, "a", registry.Publish),
    change(2, "b", registry.Submit),
    move(0),
    move(1),
  ]
  let reads = [
    read(registry.Numbered(1)),
    read(registry.Numbered(2)),
    read(registry.Labelled("production")),
  ]
  list.flatten([
    list.map(writes, forget),
    list.map(reads, forget),
    [forget(registry.read_history(store, scopes:, record:))],
  ])
}

fn forget(result: Result(a, e)) -> Result(Nil, e) {
  case result {
    Ok(_) -> Ok(Nil)
    Error(error) -> Error(error)
  }
}

pub fn a_hidden_record_looks_like_an_absent_one_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  database.publish(store, record, 1, "a")
  let assert Ok(_) = database.start(store, record, 2, "b")
  let assert Ok(_) = database.move(store, record, 1, 0, "ann")
  let before = database.history(store, record)
  use scopes <- list.each([[], ["team/other"], ["team"]])
  let hidden = answers(store, scopes, record)
  assert list.unique(hidden) == [Error(registry.NotFound)]
  assert hidden == answers(store, scopes, database.fresh())
  assert database.history(store, record) == before
}

pub fn one_of_several_scopes_is_enough_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  let assert Ok(_) = database.start(store, record, 1, "a")
  let assert Ok(#(version, "a")) =
    registry.read_version(
      store,
      scopes: ["person/ann", record.scope],
      record:,
      selector: registry.Numbered(1),
    )
  assert version.state == registry.Draft
}

pub fn scope_kind_and_name_together_are_the_key_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  let others = [
    registry.Record(..record, kind: registry.McpServer),
    registry.Record(..record, kind: registry.AgentProfile),
    registry.Record(..record, name: "year-report"),
    registry.Record(..record, scope: database.fresh().scope),
  ]
  database.publish(store, record, 1, "a")
  let assert Ok(_) = database.move(store, record, 1, 0, "ann")
  use other <- list.each(others)
  assert database.text(store, other, registry.Numbered(1))
    == Error(registry.NotFound)
  database.publish(store, other, 1, "b")
  assert database.text(store, other, registry.Labelled("production"))
    == Error(registry.NotFound)
  assert database.move(store, other, 1, 0, "ann") == Ok(registry.Done)
  assert database.text(store, other, registry.Labelled("production")) == Ok("b")
  assert database.text(store, record, registry.Labelled("production"))
    == Ok("a")
}
