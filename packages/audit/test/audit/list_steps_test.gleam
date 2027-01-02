//// What the journals tell of the steps of turns, on a real PostgreSQL.

import audit
import envoy
import gleam/dict
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import pog
import storage
import turn_journals.{Event}

fn with_db(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, 3)
  let assert Ok(started) = pog.start(config)
  run(started.data)
  process.send_exit(started.pid)
}

fn fresh_turn() -> String {
  "t-" <> int.to_string(int.random(1_000_000_000))
}

fn event(
  turn_id: String,
  kind: String,
  facts: List(#(String, String)),
) -> audit.Event {
  let facts = list.map(facts, fn(fact) { #(fact.0, audit.Code(fact.1)) })
  audit.Event(turn_id:, kind:, facts: dict.from_list(facts))
}

fn settled(turn: String, request: String, model: String) -> audit.Event {
  let facts = [
    #("request_id", turn <> "/" <> request),
    #("model_actual", model),
  ]
  event(turn, "usage.settled", facts)
}

fn numbered(journal: turn_journals.Journal) -> List(#(Int, String)) {
  list.map(journal.events, fn(found) { #(found.sequence, found.kind) })
}

pub fn the_steps_of_a_turn_end_with_its_late_money_test() -> Nil {
  use database <- with_db
  let turn = fresh_turn()
  let write = fn(run) {
    let assert Ok(_) = storage.transaction(database, fn(error) { error }, run)
    Nil
  }
  let record = fn(event) { write(audit.record(_, event)) }
  record(event(turn, "turn.started", []))
  record(event(turn, "usage.reserved", []))
  record(event(turn, "reply.text", []))
  record(settled(turn, "model-1", "big"))
  let read = fn() {
    let kinds = ["usage.reserved", "usage.settled"]
    let assert Ok(journal) = turn_journals.read(database, turn, kinds)
    #(numbered(journal), journal.final)
  }
  let first = [#(2, "usage.reserved"), #(4, "usage.settled")]
  assert read() == #(first, None)
  write(audit.record_final(_, event(turn, "turn.stopped", [])))
  assert read() == #(first, Some(5))
  write(audit.record_late(_, event(turn, "usage.released", [])))
  write(audit.record_late(_, settled(turn, "model-2/spare", "small")))
  assert read() == #(list.append(first, [#(7, "usage.settled")]), Some(5))

  let show = fn(kind, facts) {
    let turn = fresh_turn()
    record(event(turn, kind, facts))
    let assert Ok(journal) = turn_journals.read(database, turn, [kind])
    journal.events
  }
  assert show("usage.reserved", [#("request_id", "r"), #("route", "m")])
    == [Event(1, "usage.reserved", "r", "m", "", "")]
  assert show("tool.read", [#("document", "d")])
    == [Event(1, "tool.read", "", "", "d", "")]
  assert show("approval.used", [#("tool", "t"), #("person", "p")])
    == [Event(1, "approval.used", "", "", "t", "p")]

  let empty = turn_journals.read(database, turn, ["nothing"])
  assert empty == Ok(turn_journals.Journal([], Some(5)))
  assert turn_journals.read(database, fresh_turn(), ["nothing"])
    == Ok(turn_journals.Journal([], None))

  let other = fresh_turn()
  record(event(other, "agent", [#("name", "first")]))
  record(event(other, "agent", [#("name", "second")]))
  record(settled(other, "model-1", "small"))
  record(settled(other, "model-2", "big"))
  record(settled(other, "model-3/spare-2/1", "big"))
  let asked = [turn, other, fresh_turn()]
  assert turn_journals.count(database, asked, ["agent", "usage.reserved"])
    == Ok(dict.from_list([#(turn, 1), #(other, 2)]))
  assert turn_journals.models(database, asked, "/spare(-|/|$)")
    == Ok(
      dict.from_list([
        #(turn, [#("big", False), #("small", True)]),
        #(other, [#("small", False), #("big", True)]),
      ]),
    )
  let assert Ok(found) = turn_journals.first(database, asked, "agent")
  assert dict.map_values(found, fn(_, recorded) { recorded.event })
    |> dict.to_list
    == [#(other, event(other, "agent", [#("name", "first")]))]
}
