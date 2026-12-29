//// The positions of many turns on a real PostgreSQL, through the public file.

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
  let assert Ok(config) =
    storage.pool(process.new_name("positions_pool"), url, 1)
  let assert Ok(started) = pog.start(config)
  run(started.data)
  process.send_exit(started.pid)
}

fn fresh_turn() -> String {
  "p-" <> int.to_string(int.random(1_000_000_000))
}

fn event(turn_id: String) -> audit.Event {
  audit.Event(turn_id:, kind: "step", facts: dict.new())
}

pub fn many_turns_are_asked_in_one_question_test() -> Nil {
  use database <- with_db
  let running = fresh_turn()
  let ended = fresh_turn()
  let unknown = fresh_turn()
  let not_asked = fresh_turn()
  let assert Ok(Nil) = audit.record(database, event(running))
  let assert Ok(Nil) = audit.record(database, event(not_asked))
  let assert Ok(Nil) = audit.record(database, event(ended))
  let assert Ok(Nil) = audit.record_final(database, event(ended))
  // Money after the end is no step: a reader has nothing to come for.
  let assert Ok(Nil) = audit.record_late(database, event(ended))
  let assert Ok(positions) =
    audit.positions(database, [running, ended, unknown])
  assert dict.from_list(
      list.map(positions, fn(position) { #(position.turn_id, position) }),
    )
    == dict.from_list([
      #(running, audit.position(running, 1, None)),
      #(ended, audit.position(ended, 2, Some(2))),
    ])
}

pub fn no_turns_need_no_database_test() -> Nil {
  let database = pog.named_connection(process.new_name("no_pool"))
  assert audit.positions(database, []) == Ok([])
}
