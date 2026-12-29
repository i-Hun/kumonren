//// Which ended turns an exporter gets, on a real PostgreSQL, under the rules of
//// `audit_postgres_test`. Other tests leave ended turns, so a test looks only
//// for its own.

import audit
import audit/sql
import envoy
import gleam/dict
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import pog
import storage

fn with_db(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) =
    storage.pool(process.new_name("export_pool"), url, 4)
    |> result.map(pog.queue_target(_, 5000))
  let assert Ok(started) = pog.start(config)
  run(started.data)
  process.send_exit(started.pid)
}

fn running(database: pog.Connection) -> String {
  let turn_id = "export-" <> int.to_string(int.random(1_000_000_000))
  assert audit.record(database, audit.Event(turn_id, "turn.opened", dict.new()))
    == Ok(Nil)
  turn_id
}

fn ended(database: pog.Connection, kind: String) -> String {
  let turn_id = running(database)
  assert audit.record_final(database, audit.Event(turn_id, kind, dict.new()))
    == Ok(Nil)
  turn_id
}

/// Every turn that waits, in the order in which it was taken.
fn taken(database: pog.Connection) -> List(String) {
  case audit.take_ended_turn(database) {
    Ok(Some(turn_id)) -> [turn_id, ..taken(database)]
    Ok(None) -> []
    Error(failure) -> panic as storage_text(failure)
  }
}

fn storage_text(failure: storage.Failure) -> String {
  case failure {
    storage.Unavailable -> "unavailable"
    storage.Constraint(name:) -> name
    storage.Defect(detail:) -> detail
  }
}

/// Those of these turns that were taken, in the order in which they were.
fn own(taken: List(String), turns: List(String)) -> List(String) {
  list.filter(taken, list.contains(turns, _))
}

pub fn ended_turns_are_taken_once_and_in_order_test() -> Nil {
  use database <- with_db
  let turns =
    list.map(["turn.done", "turn.failed", "turn.stopped"], ended(database, _))
  assert own(taken(database), turns) == turns
  assert own(taken(database), turns) == []
}

pub fn a_running_turn_is_not_taken_test() -> Nil {
  use database <- with_db
  let turn = running(database)
  assert own(taken(database), [turn]) == []
}

pub fn a_turn_comes_back_when_its_lease_ran_out_test() -> Nil {
  use database <- with_db
  let turn = ended(database, "turn.done")
  assert own(taken(database), [turn]) == [turn]
  let assert Ok(_) = sql.end_lease(database, turn)
  assert own(taken(database), [turn]) == [turn]
  assert own(taken(database), [turn]) == []
}

pub fn a_turn_that_failed_waits_behind_new_ones_test() -> Nil {
  use database <- with_db
  let failed = ended(database, "turn.done")
  assert own(taken(database), [failed]) == [failed]
  let new = ended(database, "turn.done")
  let assert Ok(_) = sql.end_lease(database, failed)
  assert own(taken(database), [failed, new]) == [new, failed]
}

pub fn an_exported_turn_never_comes_back_test() -> Nil {
  use database <- with_db
  let turn = ended(database, "turn.done")
  assert own(taken(database), [turn]) == [turn]
  assert audit.mark_exported(database, turn) == Ok(Nil)
  let assert Ok(_) = sql.end_lease(database, turn)
  assert own(taken(database), [turn]) == []
}

pub fn only_the_last_hour_is_exported_test() -> Nil {
  use database <- with_db
  let id = int.to_string(int.random(1_000_000_000))
  let old = "export-old-" <> id
  let recent = "export-recent-" <> id
  let assert Ok(_) = sql.insert_ended_turn(database, old, 61)
  let assert Ok(_) = sql.insert_ended_turn(database, recent, 59)
  assert own(taken(database), [old, recent]) == [recent]
}

pub fn hubs_at_once_never_get_the_same_turn_test() -> Nil {
  use database <- with_db
  let _ = taken(database)
  let turns = list.repeat("turn.done", 12) |> list.map(ended(database, _))
  let inbox = process.new_subject()
  let hubs = list.repeat(Nil, 24)
  list.each(hubs, fn(_) {
    process.spawn(fn() { process.send(inbox, audit.take_ended_turn(database)) })
  })
  let first =
    list.filter_map(hubs, fn(_) {
      let assert Ok(Ok(answer)) = process.receive(inbox, within: 10_000)
      option.to_result(answer, Nil)
    })
  // A hub that lost the race got nothing: the next pass finds the rest.
  let all = own(list.append(first, taken(database)), turns)
  assert list.length(all) == 12
  assert list.length(list.unique(all)) == 12
}
