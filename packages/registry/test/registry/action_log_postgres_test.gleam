//// Every change of a record is in the action log of `audit`, on a real
//// PostgreSQL. `DATABASE_URL` must point at a disposable database with every
//// migration applied.

import audit
import gleam/dict
import gleam/list
import gleam/option.{None, Some}
import pog
import registry.{Done, Publish, Reject, Repeated, Submit}
import registry/change_state/postgres as change_state
import registry/database
import registry/domain
import registry/move_label/postgres as move_label
import registry/save_draft/postgres as save_draft
import registry/store_error

/// The entries about records of this scope, the oldest first.
fn entries(
  database: pog.Connection,
  record: registry.Record,
) -> List(audit.Action) {
  from(database, 0) |> list.filter(fn(action) { action.target == record.scope })
}

fn from(database: pog.Connection, after: Int) -> List(audit.Action) {
  let assert Ok(page) = audit.actions(database, after:, limit: 500)
  case list.last(page) {
    Ok(last) ->
      list.append(
        list.map(page, fn(entry) { entry.action }),
        from(database, last.id),
      )
    Error(Nil) -> []
  }
}

fn entry(
  record: registry.Record,
  person: String,
  name: String,
  facts: List(#(String, audit.Fact)),
) -> audit.Action {
  audit.Action(
    actor: audit.Person(person),
    on_behalf_of: None,
    name:,
    target: record.scope,
    outcome: audit.Done,
    facts: dict.from_list([
      #("kind", audit.Code("skill")),
      #("name", audit.Code("month-report")),
      ..facts
    ]),
  )
}

fn saved(version: Int, body: String) -> List(#(String, audit.Fact)) {
  [
    #("version", audit.Number(version)),
    #("sha256", audit.Code(database.digest(body))),
  ]
}

fn place(move: Int, version: Int) -> List(#(String, audit.Fact)) {
  [
    #("label", audit.Code("production")),
    #("move", audit.Number(move)),
    #("version", audit.Number(version)),
  ]
}

pub fn every_change_names_who_made_it_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  assert database.start(store, record, 1, "a") == Ok(Done)
  assert registry.save_draft(
      store,
      scopes: [record.scope],
      record:,
      version: 1,
      body: "b",
      seen: Some(database.digest("a")),
      person: "carl",
    )
    == Ok(Done)
  assert database.step(store, record, 1, "b", Submit) == Ok(Done)
  assert database.step(store, record, 1, "b", Publish) == Ok(Done)
  assert database.start(store, record, 2, "c") == Ok(Done)
  assert database.step(store, record, 2, "c", Submit) == Ok(Done)
  assert database.step(store, record, 2, "c", Reject) == Ok(Done)
  assert database.move(store, record, 1, 0, "dora") == Ok(Done)
  assert entries(database, record)
    == [
      entry(record, "ann", "registry.draft_saved", saved(1, "a")),
      entry(record, "carl", "registry.draft_saved", saved(1, "b")),
      entry(record, "bob", "registry.submitted", saved(1, "b")),
      entry(record, "bob", "registry.published", saved(1, "b")),
      entry(record, "ann", "registry.draft_saved", saved(2, "c")),
      entry(record, "bob", "registry.submitted", saved(2, "c")),
      entry(record, "bob", "registry.rejected", saved(2, "c")),
      entry(record, "dora", "registry.label_moved", place(1, 1)),
    ]
}

pub fn the_log_and_the_history_tell_the_same_moves_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  database.publish(store, record, 1, "a")
  database.publish(store, record, 2, "b")
  assert database.move(store, record, 1, 0, "ann") == Ok(Done)
  assert database.move(store, record, 2, 1, "ann") == Ok(Done)
  assert database.move(store, record, 1, 2, "bob") == Ok(Done)
  assert database.moves(store, record)
    == [#(1, "ann"), #(2, "ann"), #(1, "bob")]
  assert list.filter(entries(database, record), fn(action) {
      action.name == "registry.label_moved"
    })
    == [
      entry(record, "ann", "registry.label_moved", place(1, 1)),
      entry(record, "ann", "registry.label_moved", place(2, 2)),
      entry(record, "bob", "registry.label_moved", place(3, 1)),
    ]
}

pub fn what_changes_nothing_is_not_in_the_log_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  database.publish(store, record, 1, "a")
  let assert Ok(Done) = database.move(store, record, 1, 0, "ann")
  let assert Ok(Done) = database.start(store, record, 2, "b")
  let before = entries(database, record)
  // Repeats.
  assert database.start(store, record, 2, "b") == Ok(Repeated)
  assert database.step(store, record, 1, "a", Publish) == Ok(Repeated)
  assert database.move(store, record, 1, 0, "ann") == Ok(Repeated)
  // Refusals.
  assert database.start(store, record, 3, "c") == Error(registry.DraftExists(2))
  assert database.step(store, record, 2, "b", Publish)
    == Error(registry.WrongState(registry.Draft))
  assert database.move(store, record, 2, 1, "ann")
    == Error(registry.WrongState(registry.Draft))
  assert entries(database, record) == before
}

pub fn of_two_moves_at_once_one_is_in_the_log_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  database.publish(store, record, 1, "a")
  let before = list.length(entries(database, record))
  let _ =
    database.at_once([
      fn() { database.move(store, record, 1, 0, "ann") },
      fn() { database.move(store, record, 1, 0, "bob") },
    ])
  let assert [#(1, person)] = database.moves(store, record)
  assert list.drop(entries(database, record), before)
    == [entry(record, person, "registry.label_moved", place(1, 1))]
}

pub fn a_change_and_its_entry_are_stored_or_neither_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  database.publish(store, record, 1, "a")
  let before = entries(database, record)
  let assert Error(pog.TransactionRolledBack(Nil)) =
    pog.transaction(database, fn(transaction) {
      let inside = registry.in_transaction(transaction)
      let assert Ok(Done) = database.move(inside, record, 1, 0, "ann")
      let assert Ok(Done) = database.start(inside, record, 2, "b")
      let assert Ok(Done) = database.step(inside, record, 2, "b", Submit)
      Error(Nil)
    })
  assert entries(database, record) == before
  assert #(database.moves(store, record), database.states(store, record))
    == #([], [#(1, registry.Published)])
}

/// The store is called past the handlers, which would refuse such a person.
pub fn a_change_with_a_refused_entry_does_not_count_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  database.publish(store, record, 1, "a")
  let assert Ok(Done) = database.start(store, record, 2, "b")
  let before = #(database.history(store, record), entries(database, record))
  let assert Ok(target) =
    domain.target(
      scopes: [record.scope],
      scope: record.scope,
      kind: domain.Skill,
      name: record.name,
    )
  let assert Ok(text) = domain.text("c")
  let person = "a b"
  let assert Error(store_error.StoreDefect(..)) =
    save_draft.save(
      store,
      target,
      domain.DraftWrite(
        version: 2,
        text:,
        seen: Some(database.digest("b")),
        person:,
      ),
    )
  let assert Error(store_error.StoreDefect(..)) =
    change_state.change(
      store,
      target,
      domain.Change(
        version: 2,
        sha256: database.digest("b"),
        step: domain.Submit,
        person:,
      ),
    )
  let assert Error(store_error.StoreDefect(..)) =
    move_label.move(
      store,
      target,
      domain.LabelMove(label: "production", version: 1, seen: 0, person:),
    )
  assert #(database.history(store, record), entries(database, record)) == before
}
