//// Reading the action log while others write it, and its way to a
//// destination, on a real PostgreSQL.

import audit
import envoy
import gleam/dict
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import pog
import storage

fn with_db(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("find_pool"), url, 4)
  let assert Ok(started) = pog.start(config)
  run(started.data)
  process.send_exit(started.pid)
}

fn action(name: String, target: String) -> audit.Action {
  audit.Action(
    actor: audit.Installation,
    on_behalf_of: None,
    name:,
    target:,
    outcome: audit.Done,
    facts: dict.new(),
  )
}

fn fresh() -> String {
  "thing." <> int.to_string(int.random(1_000_000_000))
}

fn named(name: String) -> audit.Filter {
  audit.Filter(
    person: None,
    name: Some(name),
    from: None,
    until: None,
    team: None,
  )
}

fn targets(entries: List(audit.RecordedAction)) -> List(String) {
  list.map(entries, fn(entry) { entry.action.target })
}

/// Writes an entry in a transaction that stays open until the returned subject
/// gets a message.
fn hold(
  database: pog.Connection,
  entry: audit.Action,
) -> #(process.Subject(Nil), process.Subject(Nil)) {
  let written = process.new_subject()
  let ended = process.new_subject()
  process.spawn(fn() {
    let commit = process.new_subject()
    let assert Ok(Nil) =
      storage.transaction(
        database,
        on_failure: fn(failure) { failure },
        run: fn(transaction) {
          let assert Ok(Nil) = audit.record_action(transaction, entry)
          process.send(written, commit)
          let assert Ok(Nil) = process.receive(commit, 4000)
          Ok(Nil)
        },
      )
    process.send(ended, Nil)
  })
  let assert Ok(commit) = process.receive(written, 4000)
  #(commit, ended)
}

/// The number of an entry is given before its transaction commits. A reader
/// that passed it would miss it on every later page, so the reader waits.
pub fn a_page_waits_for_an_entry_with_a_lower_number_test() -> Nil {
  use database <- with_db
  let name = fresh()
  let #(commit, ended) = hold(database, action(name, "first"))
  let assert Ok(Nil) = audit.record_action(database, action(name, "second"))
  let read = process.new_subject()
  process.spawn(fn() {
    process.send(
      read,
      audit.latest_actions(database, named(name), below: None, limit: 1),
    )
  })
  assert process.receive(read, 300) == Error(Nil)
  process.send(commit, Nil)
  let assert Ok(Nil) = process.receive(ended, 4000)
  let assert Ok(Ok(page)) = process.receive(read, 4000)
  assert targets(page.0) == ["second"]
  let assert Some(older) = page.1
  // What is written after the first page is above it and in no later page.
  let assert Ok(Nil) = audit.record_action(database, action(name, "third"))
  let assert Ok(rest) =
    audit.latest_actions(database, named(name), below: Some(older), limit: 1)
  assert targets(rest.0) == ["first"]
  assert rest.1 == None
}

pub fn pages_hold_every_entry_once_under_many_writers_test() -> Nil {
  use database <- with_db
  let name = fresh()
  let done = process.new_subject()
  let writers = [1, 2]
  let numbers = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15]
  list.each(writers, fn(writer) {
    process.spawn(fn() {
      list.each(numbers, fn(number) {
        let target = int.to_string(writer * 100 + number)
        let assert Ok(Nil) = audit.record_action(database, action(name, target))
      })
      process.send(done, Nil)
    })
  })
  let first = read_all(database, name)
  list.each(writers, fn(_) {
    let assert Ok(Nil) = process.receive(done, 4000)
  })
  let last = read_all(database, name)
  // The first reading is what the last one holds from some entry on: nothing
  // is missing in its middle.
  assert list.unique(last) == last
  assert list.length(last) == 30
  assert list.drop(last, 30 - list.length(first)) == first
}

pub fn exact_actions_see_own_writes_without_waiting_test() -> Nil {
  use database <- with_db
  let name = fresh()
  let target = fresh()
  let person = Some("ann")
  let first =
    audit.Action(
      actor: audit.Engine,
      on_behalf_of: person,
      name:,
      target:,
      outcome: audit.Done,
      facts: dict.from_list([#("version", audit.Number(1))]),
    )
  let second =
    audit.Action(
      ..first,
      facts: dict.from_list([#("version", audit.Number(2))]),
    )
  let #(commit, ended) = hold(database, action(name, "unrelated"))
  let found =
    storage.transaction(
      database,
      on_failure: fn(failure) { failure },
      run: fn(transaction) {
        list.each(
          [
            first,
            audit.Action(..first, name: "other.action"),
            audit.Action(..first, target: "other-target"),
            audit.Action(..first, actor: audit.Person("ann")),
            audit.Action(..first, on_behalf_of: None),
            audit.Action(..first, outcome: audit.Denied),
            second,
          ],
          fn(entry) {
            let assert Ok(Nil) = audit.record_action(transaction, entry)
            Nil
          },
        )
        audit.exact_actions(
          transaction,
          name:,
          target:,
          actor: audit.Engine,
          on_behalf_of: person,
          outcome: audit.Done,
        )
      },
    )
  process.send(commit, Nil)
  let assert Ok(Nil) = process.receive(ended, 4000)
  let assert Ok(entries) = found
  assert list.map(entries, fn(entry) { entry.action }) == [second, first]
}

fn read_all(database: pog.Connection, name: String) -> List(String) {
  read_below(database, name, None)
}

fn read_below(
  database: pog.Connection,
  name: String,
  below: option.Option(Int),
) -> List(String) {
  let assert Ok(page) =
    audit.latest_actions(database, named(name), below:, limit: 4)
  case page.1 {
    Some(older) ->
      list.append(targets(page.0), read_below(database, name, Some(older)))
    None -> targets(page.0)
  }
}

pub fn a_reader_gives_up_on_a_writer_that_does_not_end_test() -> Nil {
  use database <- with_db
  let name = fresh()
  let #(commit, ended) = hold(database, action(name, "held"))
  assert audit.latest_actions(database, named(name), below: None, limit: 1)
    == Error(storage.Unavailable)
  process.send(commit, Nil)
  let assert Ok(Nil) = process.receive(ended, 4000)
  Nil
}

pub fn a_destination_gets_each_entry_until_it_took_it_test() -> Nil {
  use database <- with_db
  skip_all(database)
  let name = fresh()
  let assert Ok(Nil) = audit.record_action(database, action(name, "one"))
  let assert Ok(Nil) = audit.record_action(database, action(name, "two"))
  let assert Ok(first) = audit.take_unsent_actions(database, limit: 1)
  assert targets(first) == ["one"]
  // Leased: nobody else gets them meanwhile.
  assert audit.take_unsent_actions(database, limit: 10) == Ok([])
  let assert [one] = first
  assert audit.actions_sent(database, one.id) == Ok(Nil)
  let assert Ok(next) = audit.take_unsent_actions(database, limit: 10)
  assert targets(next) == ["two"]
  let assert [two] = next
  assert audit.actions_sent(database, two.id) == Ok(Nil)
  // Nothing waits, and no lease stays behind.
  assert audit.take_unsent_actions(database, limit: 10) == Ok([])
  let assert Ok(Nil) = audit.record_action(database, action(name, "three"))
  let assert Ok(third) = audit.take_unsent_actions(database, limit: 10)
  assert targets(third) == ["three"]
  // The position never goes back.
  let assert [three] = third
  assert audit.actions_sent(database, three.id) == Ok(Nil)
  assert audit.actions_sent(database, one.id) == Ok(Nil)
  assert audit.take_unsent_actions(database, limit: 10) == Ok([])
}

fn skip_all(database: pog.Connection) -> Nil {
  let assert Ok(entries) = audit.take_unsent_actions(database, limit: 500)
  case list.last(entries) {
    Ok(last) -> {
      let assert Ok(Nil) = audit.actions_sent(database, last.id)
      skip_all(database)
    }
    Error(Nil) -> Nil
  }
}
