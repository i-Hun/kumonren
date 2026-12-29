//// A record that the agent of a person wrote for them.

import audit
import gleam/dict
import gleam/erlang/process
import gleam/list
import gleam/option.{None}
import gleam/string
import memory
import memory/database
import memory/database/sql
import pog

pub fn a_record_of_the_agent_names_its_turn_test() -> Nil {
  use conn <- database.with_db
  let ann = database.someone(conn)
  let store = memory.postgres(conn)
  let id = database.fresh("m")
  let turn_id = database.fresh("turn")
  let remember = fn(text) {
    memory.remember(store, person: ann, record_id: id, turn_id:, text:)
  }
  assert remember("Ann decided on Gleam.") == Ok(memory.Applied)
  assert remember("Ann decided on Gleam.") == Ok(memory.Repeated)
  assert remember("Something else.") == Error(memory.IdReused)
  let assert Ok([record]) = memory.records(store, person: ann)
  assert record.owner == memory.Personal(ann)
  assert record.origin == memory.ByAgent(author: ann, turn_id:)

  // The action log has the turn and never the text.
  let assert [entry] =
    list.filter(all_after(conn, 0), fn(entry) {
      entry.actor == audit.Person(ann)
      && string.starts_with(entry.name, "memory.")
    })
  assert entry.name == "memory.added"
  assert dict.to_list(entry.facts) == [#("turn_id", audit.Code(turn_id))]
  assert !string.contains(string.inspect(entry), "Gleam")
}

fn all_after(conn: pog.Connection, after: Int) -> List(audit.Action) {
  let assert Ok(page) = audit.actions(conn, after:, limit: 1000)
  case list.last(page) {
    Error(Nil) -> []
    Ok(last) ->
      list.append(
        list.map(page, fn(entry) { entry.action }),
        all_after(conn, last.id),
      )
  }
}

pub fn the_person_corrects_such_a_record_and_a_copy_is_shared_test() -> Nil {
  use conn <- database.with_db
  let team = database.team(conn)
  let ann = database.member(conn, team)
  let store = memory.postgres(conn)
  let id = database.fresh("m")
  let turn_id = database.fresh("turn")
  let assert Ok(memory.Applied) =
    memory.remember(store, person: ann, record_id: id, turn_id:, text: "One.")
  let assert Ok(Nil) =
    memory.correct(store, ann, None, record_id: id, text: "Two.")
  let assert Ok([record]) = memory.records(store, person: ann)
  assert #(record.text, record.origin)
    == #("Two.", memory.ByAgent(author: ann, turn_id:))
  let copy = database.shared(conn, ann, id, team)
  let assert Ok(records) = memory.team_records(store, person: ann, team: team.0)
  assert list.map(records, fn(record) { #(record.record_id, record.origin) })
    == [#(copy, memory.Shared(author: ann, source_id: id))]
  assert memory.delete(store, ann, None, record_id: id) == Ok(Nil)
}

pub fn the_rules_of_a_text_are_those_of_a_person_test() -> Nil {
  use conn <- database.with_db
  let ann = database.someone(conn)
  assert memory.check_text("a fact") == Ok(Nil)
  assert memory.check_text(" ") == Error(memory.Invalid("text"))
  assert memory.check_text(string.repeat("a", 4001))
    == Error(memory.Invalid("text"))
  assert memory.remember(
      memory.postgres(conn),
      person: ann,
      record_id: database.fresh("m"),
      turn_id: "t",
      text: " ",
    )
    == Error(memory.Invalid("text"))
}

pub fn a_record_that_the_person_deleted_is_not_remembered_again_test() -> Nil {
  use conn <- database.with_db
  let ann = database.someone(conn)
  let store = memory.postgres(conn)
  let id = database.fresh("m")
  let remember = fn(text) {
    memory.remember(store, person: ann, record_id: id, turn_id: "t", text:)
  }
  assert remember("A fact.") == Ok(memory.Applied)
  // The engine asks again before the deletion, and once more after it.
  assert remember("A fact.") == Ok(memory.Repeated)
  assert memory.delete(store, ann, None, record_id: id) == Ok(Nil)
  assert remember("A fact.") == Error(memory.Deleted)
  assert remember("Another text.") == Error(memory.Deleted)
  assert memory.records(store, person: ann) == Ok([])
  // The idempotency key of a person works as before.
  let mine = database.added(conn, ann, "Mine.")
  let assert Ok(Nil) = memory.delete(store, ann, None, record_id: mine)
  assert memory.add(store, person: ann, record_id: mine, text: "Mine.")
    == Ok(memory.Applied)
}

/// The deletion has removed the row and not committed yet: it waits for the
/// entry of the index, which the test holds. The repeat comes then.
pub fn a_repeat_at_once_with_the_deletion_does_not_bring_it_back_test() -> Nil {
  use conn <- database.with_db
  let ann = database.someone(conn)
  let store = memory.postgres(conn)
  let id = database.fresh("m")
  let remember = fn() {
    memory.remember(store, person: ann, record_id: id, turn_id: "t", text: "x")
  }
  let assert Ok(memory.Applied) = remember()
  let release = hold_change(conn, id)
  let deleted = later(fn() { memory.delete(store, ann, None, record_id: id) })
  process.sleep(300)
  let repeated = later(remember)
  process.sleep(300)
  assert process.receive(deleted, within: 0) == Error(Nil)
  assert process.receive(repeated, within: 0) == Error(Nil)
  release()
  assert process.receive(deleted, within: 10_000) == Ok(Ok(Nil))
  assert process.receive(repeated, within: 10_000) == Ok(Error(memory.Deleted))
  assert memory.records(store, person: ann) == Ok([])
}

fn later(job: fn() -> a) -> process.Subject(a) {
  let done = process.new_subject()
  process.spawn(fn() { process.send(done, job()) })
  done
}

/// Holds the entry until the returned function is called.
fn hold_change(conn: pog.Connection, id: String) -> fn() -> Nil {
  let held = process.new_subject()
  process.spawn(fn() {
    let release = process.new_subject()
    let assert Ok(Nil) =
      pog.transaction(conn, fn(transaction) {
        let assert Ok(found) = sql.hold_change(transaction, id)
        assert found.count == 1
        process.send(held, release)
        let assert Ok(Nil) = process.receive(release, within: 10_000)
        Ok(Nil)
      })
  })
  let assert Ok(release) = process.receive(held, within: 10_000)
  fn() { process.send(release, Nil) }
}
