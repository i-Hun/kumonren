//// The journal on a real PostgreSQL. `DATABASE_URL` must point at a disposable
//// database with every migration applied; without it the test fails.

import audit
import audit/sql
import envoy
import gleam/dict.{type Dict}
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/option.{type Option, Some}
import gleam/order
import gleam/result
import gleam/string
import gleam/time/timestamp
import pog
import storage
import turn_journals

const code = "sha256:abc-123"

/// One pool per test, and gleeunit runs tests at the same time: the pool stays
/// at 3 so a whole run keeps inside the default PostgreSQL limit of 100
/// clients. A test that starts 20 jobs at once still does real contention,
/// its jobs queue on the pool, so the queue target is raised far above the
/// 50 ms default that would drop them.
fn with_db(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) =
    storage.pool(process.new_name("test_pool"), url, 3)
    |> result.map(pog.queue_target(_, 5000))
  let assert Ok(started) = pog.start(config)
  run(started.data)
}

fn fresh_turn() -> String {
  "t-" <> int.to_string(int.random(1_000_000_000))
}

fn keep(error: storage.Failure) -> storage.Failure {
  error
}

fn numbers(count: Int) -> List(Int) {
  int.range(from: 1, to: count + 1, with: [], run: list.prepend)
  |> list.reverse
}

/// Runs every job at the same time and returns all results.
fn at_once(jobs: List(fn() -> a)) -> List(a) {
  let inbox: Subject(a) = process.new_subject()
  list.each(jobs, fn(job) { process.spawn(fn() { process.send(inbox, job()) }) })
  list.map(jobs, fn(_) {
    let assert Ok(value) = process.receive(inbox, within: 10_000)
    value
  })
}

fn facts_of(pairs: List(#(String, audit.Fact))) -> Dict(String, audit.Fact) {
  dict.from_list(pairs)
}

fn one_fact(name: String, fact: audit.Fact) -> Dict(String, audit.Fact) {
  facts_of([#(name, fact)])
}

fn event(
  turn_id: String,
  kind: String,
  facts: Dict(String, audit.Fact),
) -> audit.Event {
  audit.Event(turn_id:, kind:, facts:)
}

fn record(
  database: pog.Connection,
  event: audit.Event,
) -> Result(Nil, storage.Failure) {
  storage.transaction(database, on_failure: keep, run: fn(transaction) {
    audit.record(transaction, event)
  })
}

fn record_number(
  database: pog.Connection,
  turn_id: String,
  number: Int,
) -> Result(Nil, storage.Failure) {
  record(
    database,
    event(turn_id, "number", one_fact("number", audit.Number(number))),
  )
}

fn pair_facts(number: Int, slot: Int) -> Dict(String, audit.Fact) {
  facts_of([
    #("pair", audit.Number(number)),
    #("slot", audit.Number(slot)),
  ])
}

fn record_pair(
  database: pog.Connection,
  turn_id: String,
  number: Int,
) -> Result(Nil, storage.Failure) {
  storage.transaction(database, on_failure: keep, run: fn(transaction) {
    use _ <- result.try(audit.record(
      transaction,
      event(turn_id, "pair", pair_facts(number, 1)),
    ))
    audit.record(transaction, event(turn_id, "pair", pair_facts(number, 2)))
  })
}

fn numeric_fact(facts: Dict(String, audit.Fact), name: String) -> Int {
  case dict.get(facts, name) {
    Ok(audit.Number(value)) -> value
    Ok(audit.Code(_)) | Error(Nil) -> -1
  }
}

fn refused_change(
  database: pog.Connection,
  change: fn(pog.Connection) -> Result(pog.Returned(Nil), pog.QueryError),
) -> storage.Failure {
  let assert Error(failure) =
    storage.transaction(database, on_failure: keep, run: fn(transaction) {
      change(transaction)
      |> result.map(fn(_) { Nil })
      |> result.map_error(storage.failure)
    })
  failure
}

pub fn events_are_numbered_per_turn_test() -> Nil {
  use database <- with_db
  let turn_id = fresh_turn()
  let first = event(turn_id, "message", one_fact("count", audit.Number(1)))
  let second = event(turn_id, "tool", one_fact("count", audit.Number(0)))
  let third = event(turn_id, "answer", one_fact("digest", audit.Code(code)))
  assert record(database, first) == Ok(Nil)
  assert record(database, second) == Ok(Nil)
  assert record(database, third) == Ok(Nil)
  let assert Ok([one, two, three]) = audit.events(database, turn_id)
  assert one.sequence == 1
  assert one.event.kind == "message"
  assert one.event.facts == one_fact("count", audit.Number(1))
  assert two.sequence == 2
  assert two.event.kind == "tool"
  assert three.sequence == 3
  assert timestamp.compare(one.created_at, two.created_at) == order.Lt
  assert timestamp.compare(two.created_at, three.created_at) == order.Lt

  let other = fresh_turn()
  assert record(database, event(other, "message", dict.new())) == Ok(Nil)
  let assert Ok([other_event]) = audit.events(database, other)
  assert other_event.sequence == 1

  assert audit.events(database, fresh_turn()) == Ok([])
}

pub fn concurrent_events_get_all_numbers_test() -> Nil {
  use database <- with_db
  let turn_id = fresh_turn()
  let jobs =
    numbers(20)
    |> list.map(fn(number) { fn() { record_number(database, turn_id, number) } })
  assert list.all(at_once(jobs), result.is_ok)
  let assert Ok(events) = audit.events(database, turn_id)
  assert list.map(events, fn(event) { event.sequence }) == numbers(20)
  let stored =
    events
    |> list.map(fn(event) { numeric_fact(event.event.facts, "number") })
    |> list.sort(int.compare)
  assert stored == numbers(20)
}

pub fn two_events_of_one_transaction_stay_neighbours_test() -> Nil {
  use database <- with_db
  let turn_id = fresh_turn()
  let jobs =
    numbers(11)
    |> list.map(fn(number) { fn() { record_pair(database, turn_id, number) } })
  assert list.all(at_once(jobs), result.is_ok)
  let assert Ok(events) = audit.events(database, turn_id)
  assert list.map(events, fn(event) { event.sequence }) == numbers(22)
  list.each(numbers(11), fn(number) {
    let sequences =
      events
      |> list.filter(fn(event) {
        numeric_fact(event.event.facts, "pair") == number
      })
      |> list.map(fn(event) { event.sequence })
    let assert [first, second] = sequences
    assert second == first + 1
  })
}

pub fn rolled_back_event_leaves_no_gap_test() -> Nil {
  use database <- with_db
  let turn_id = fresh_turn()
  assert record(database, event(turn_id, "first", dict.new())) == Ok(Nil)
  let rolled_back =
    storage.transaction(database, on_failure: keep, run: fn(transaction) {
      use _ <- result.try(audit.record(
        transaction,
        event(turn_id, "rolled-back", dict.new()),
      ))
      Error(storage.Unavailable)
    })
  assert rolled_back == Error(storage.Unavailable)
  assert record(database, event(turn_id, "next", dict.new())) == Ok(Nil)
  let assert Ok([first, next]) = audit.events(database, turn_id)
  assert first.sequence == 1
  assert next.sequence == 2
  assert next.event.kind == "next"
}

pub fn changes_are_refused_test() -> Nil {
  use database <- with_db
  let turn_id = fresh_turn()
  let stored = event(turn_id, "message", one_fact("digest", audit.Code(code)))
  assert record(database, stored) == Ok(Nil)
  let refused = storage.Defect("P0001 raise_exception")
  assert refused_change(database, fn(transaction) {
      sql.change_event(transaction, turn_id)
    })
    == refused
  assert refused_change(database, fn(transaction) {
      sql.delete_event(transaction, turn_id)
    })
    == refused
  assert refused_change(database, fn(transaction) {
      sql.truncate_events(transaction)
    })
    == refused
  // The trigger fires even when the statement touches no row of the turn.
  let empty = fresh_turn()
  assert refused_change(database, fn(transaction) {
      sql.change_event(transaction, empty)
    })
    == refused
  assert refused_change(database, fn(transaction) {
      sql.delete_event(transaction, empty)
    })
    == refused
  let assert Ok([after]) = audit.events(database, turn_id)
  assert after.event.kind == "message"
  assert after.event.facts == one_fact("digest", audit.Code(code))
}

pub fn prose_is_refused_and_not_stored_test() -> Nil {
  use database <- with_db
  let turn_id = fresh_turn()
  let prose = "the report says the user asked for the password"
  let refused =
    storage.transaction(database, on_failure: keep, run: fn(transaction) {
      audit.record(
        transaction,
        event(turn_id, "attempt", one_fact("text", audit.Code(prose))),
      )
    })
  let assert Error(storage.Defect(detail)) = refused
  assert !string.contains(detail, prose)
  assert audit.events(database, turn_id) == Ok([])
}

pub fn nothing_follows_the_final_event_test() -> Nil {
  use database <- with_db
  let turn_id = fresh_turn()
  assert record_number(database, turn_id, 1) == Ok(Nil)
  assert end(database, turn_id, "end") == Ok(Nil)
  let ended = Error(storage.Constraint("turn_has_ended"))
  assert record_number(database, turn_id, 2) == ended
  assert end(database, turn_id, "second-end") == ended
  // Money of an admitted request is still recorded, in its own series, and
  // opens the journal again to no one.
  assert late(database, turn_id) == Ok(Nil)
  assert late(database, turn_id) == Ok(Nil)
  assert record_number(database, turn_id, 3) == ended
  assert journal(database, turn_id) == [#(1, "number"), #(2, "end")]
  assert late_series(database, turn_id) == [#(1, "late"), #(2, "late")]
}

pub fn money_of_a_running_turn_is_a_step_of_its_journal_test() -> Nil {
  use database <- with_db
  let turn_id = fresh_turn()
  assert record_number(database, turn_id, 1) == Ok(Nil)
  assert late(database, turn_id) == Ok(Nil)
  assert journal(database, turn_id) == [#(1, "number"), #(2, "late")]
  assert audit.late_events(database, turn_id) == Ok([])
  assert end(database, turn_id, "end") == Ok(Nil)
  assert late(database, turn_id) == Ok(Nil)
  assert journal(database, turn_id)
    == [#(1, "number"), #(2, "late"), #(3, "end")]
  assert late_series(database, turn_id) == [#(1, "late")]
}

pub fn a_single_final_event_closes_the_turn_test() -> Nil {
  use database <- with_db
  let turn_id = fresh_turn()
  assert end(database, turn_id, "end") == Ok(Nil)
  assert journal(database, turn_id) == [#(1, "end")]
  assert record_number(database, turn_id, 1)
    == Error(storage.Constraint("turn_has_ended"))
  assert late(database, turn_id) == Ok(Nil)
  assert journal(database, turn_id) == [#(1, "end")]
  assert late_series(database, turn_id) == [#(1, "late")]
}

pub fn the_final_event_is_the_last_number_of_the_journal_test() -> Nil {
  use database <- with_db
  let turn_id = fresh_turn()
  assert record_number(database, turn_id, 1) == Ok(Nil)
  assert end(database, turn_id, "end") == Ok(Nil)
  assert counter(database, turn_id) == #(2, Some(2))
  // A late event keeps both numbers of the counter where they were.
  assert late(database, turn_id) == Ok(Nil)
  assert counter(database, turn_id) == #(2, Some(2))
  let single = fresh_turn()
  assert end(database, single, "end") == Ok(Nil)
  assert counter(database, single) == #(1, Some(1))
}

pub fn late_events_of_an_ended_turn_are_numbered_test() -> Nil {
  use database <- with_db
  let turn_id = fresh_turn()
  assert end(database, turn_id, "end") == Ok(Nil)
  let jobs =
    numbers(20)
    |> list.map(fn(_) { fn() { late(database, turn_id) } })
  assert list.all(at_once(jobs), result.is_ok)
  let assert Ok(events) = audit.late_events(database, turn_id)
  assert list.map(events, fn(event) { event.sequence }) == numbers(20)
  assert list.all(events, fn(event) { event.event.kind == "late" })
  assert journal(database, turn_id) == [#(1, "end")]
}

pub fn many_turns_are_read_as_each_alone_without_text_test() -> Nil {
  use database <- with_db
  let #(ended, open) = #(fresh_turn(), fresh_turn())
  let part = one_fact("text_part", audit.Number(1))
  assert record(database, event(ended, "reply.text", part)) == Ok(Nil)
  assert record_number(database, open, 1) == Ok(Nil)
  assert record_number(database, ended, 2) == Ok(Nil)
  assert end(database, ended, "end") == Ok(Nil)
  assert late(database, ended) == Ok(Nil)
  let assert Ok(found) =
    turn_journals.read(database, [ended, open, fresh_turn()])
  assert dict.size(found) == 2
  use turn <- list.each([ended, open])
  let assert Ok(events) = audit.events(database, turn)
  let assert Ok(late) = audit.late_events(database, turn)
  let plain = list.map(_, fn(row: audit.Recorded) { row.event })
  let events = list.filter(events, fn(row) { row.event.kind != "reply.text" })
  assert dict.get(found, turn)
    == Ok(turn_journals.Journal(plain(events), plain(late)))
}

pub fn an_end_among_late_writers_test() -> Nil {
  use database <- with_db
  let turn_id = fresh_turn()
  assert record_number(database, turn_id, 0) == Ok(Nil)
  let writers =
    numbers(20)
    |> list.map(fn(_) { fn() { late(database, turn_id) } })
  let #(before, after) = list.split(writers, 10)
  let results =
    at_once(
      list.flatten([before, [fn() { end(database, turn_id, "end") }], after]),
    )
  assert list.all(results, result.is_ok)
  let assert Ok(events) = audit.events(database, turn_id)
  let assert Ok(late) = audit.late_events(database, turn_id)
  // Every late event is stored once, in one of the two series.
  assert list.length(events) + list.length(late) == 22
  let assert Ok(last) = list.last(events)
  assert last.event.kind == "end"
  let assert [first, ..steps] = events
  assert first.event.kind == "number"
  assert list.last(steps) == Ok(last)
  assert list.count(steps, fn(event) { event.event.kind == "late" })
    == list.length(events) - 2
  assert list.map(events, fn(event) { event.sequence })
    == numbers(list.length(events))
  assert list.map(late, fn(event) { event.sequence })
    == numbers(list.length(late))
  assert list.all(late, fn(event) { event.event.kind == "late" })
}

pub fn late_events_are_append_only_test() -> Nil {
  use database <- with_db
  let turn_id = fresh_turn()
  assert end(database, turn_id, "end") == Ok(Nil)
  assert late(database, turn_id) == Ok(Nil)
  let refused = storage.Defect("P0001 raise_exception")
  assert refused_change(database, fn(transaction) {
      sql.change_late_event(transaction, turn_id)
    })
    == refused
  assert refused_change(database, fn(transaction) {
      sql.delete_late_event(transaction, turn_id)
    })
    == refused
  assert refused_change(database, fn(transaction) {
      sql.truncate_late_events(transaction)
    })
    == refused
  assert late_series(database, turn_id) == [#(1, "late")]
  assert late(database, turn_id) == Ok(Nil)
  assert late_series(database, turn_id) == [#(1, "late"), #(2, "late")]
}

pub fn an_end_among_other_writers_is_the_last_event_test() -> Nil {
  use database <- with_db
  let turn_id = fresh_turn()
  assert record_number(database, turn_id, 0) == Ok(Nil)
  let writers =
    numbers(20)
    |> list.map(fn(number) { fn() { record_number(database, turn_id, number) } })
  let #(before, after) = list.split(writers, 10)
  let results =
    at_once(
      list.flatten([before, [fn() { end(database, turn_id, "end") }], after]),
    )
  let assert Ok(events) = audit.events(database, turn_id)
  let assert Ok(last) = list.last(events)
  assert last.event.kind == "end"
  // Every accepted event is stored, every other one was refused.
  assert list.count(results, result.is_ok) + 1 == list.length(events)
}

fn end(
  database: pog.Connection,
  turn_id: String,
  kind: String,
) -> Result(Nil, storage.Failure) {
  storage.transaction(database, on_failure: keep, run: fn(transaction) {
    audit.record_final(transaction, event(turn_id, kind, dict.new()))
  })
}

fn late(
  database: pog.Connection,
  turn_id: String,
) -> Result(Nil, storage.Failure) {
  storage.transaction(database, on_failure: keep, run: fn(transaction) {
    audit.record_late(transaction, event(turn_id, "late", dict.new()))
  })
}

fn journal(database: pog.Connection, turn_id: String) -> List(#(Int, String)) {
  let assert Ok(events) = audit.events(database, turn_id)
  list.map(events, fn(event) { #(event.sequence, event.event.kind) })
}

fn late_series(
  database: pog.Connection,
  turn_id: String,
) -> List(#(Int, String)) {
  let assert Ok(events) = audit.late_events(database, turn_id)
  list.map(events, fn(event) { #(event.sequence, event.event.kind) })
}

fn counter(database: pog.Connection, turn_id: String) -> #(Int, Option(Int)) {
  let assert Ok(returned) = sql.read_counter(database, turn_id)
  let assert [row] = returned.rows
  #(row.last_sequence, row.final_sequence)
}
