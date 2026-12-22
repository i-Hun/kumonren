//// The journal on a real PostgreSQL. `DATABASE_URL` must point at a disposable
//// database with every migration applied; without it the test fails.

import audit
import audit/sql
import envoy
import gleam/dict.{type Dict}
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/order
import gleam/result
import gleam/string
import gleam/time/timestamp
import pog
import storage

const code = "sha256:abc-123"

fn with_db(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, 10)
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
  db: pog.Connection,
  event: audit.Event,
) -> Result(Nil, storage.Failure) {
  storage.transaction(db, on_failure: keep, run: fn(tx) {
    audit.record(tx, event)
  })
}

fn record_number(
  db: pog.Connection,
  turn_id: String,
  number: Int,
) -> Result(Nil, storage.Failure) {
  record(db, event(turn_id, "number", one_fact("number", audit.Number(number))))
}

fn pair_facts(number: Int, slot: Int) -> Dict(String, audit.Fact) {
  facts_of([
    #("pair", audit.Number(number)),
    #("slot", audit.Number(slot)),
  ])
}

fn record_pair(
  db: pog.Connection,
  turn_id: String,
  number: Int,
) -> Result(Nil, storage.Failure) {
  storage.transaction(db, on_failure: keep, run: fn(tx) {
    use _ <- result.try(audit.record(
      tx,
      event(turn_id, "pair", pair_facts(number, 1)),
    ))
    audit.record(tx, event(turn_id, "pair", pair_facts(number, 2)))
  })
}

fn numeric_fact(facts: Dict(String, audit.Fact), name: String) -> Int {
  case dict.get(facts, name) {
    Ok(audit.Number(value)) -> value
    _ -> -1
  }
}

fn refused_change(
  db: pog.Connection,
  change: fn(pog.Connection) -> Result(pog.Returned(Nil), pog.QueryError),
) -> storage.Failure {
  let assert Error(failure) =
    storage.transaction(db, on_failure: keep, run: fn(tx) {
      change(tx)
      |> result.map(fn(_) { Nil })
      |> result.map_error(storage.failure)
    })
  failure
}

pub fn events_are_numbered_per_turn_test() {
  use db <- with_db
  let turn_id = fresh_turn()
  let first = event(turn_id, "message", one_fact("count", audit.Number(1)))
  let second = event(turn_id, "tool", one_fact("count", audit.Number(0)))
  let third = event(turn_id, "answer", one_fact("digest", audit.Code(code)))
  assert record(db, first) == Ok(Nil)
  assert record(db, second) == Ok(Nil)
  assert record(db, third) == Ok(Nil)
  let assert Ok([one, two, three]) = audit.events(db, turn_id)
  assert one.sequence == 1
  assert one.event.kind == "message"
  assert one.event.facts == one_fact("count", audit.Number(1))
  assert two.sequence == 2
  assert two.event.kind == "tool"
  assert three.sequence == 3
  assert timestamp.compare(one.created_at, two.created_at) == order.Lt
  assert timestamp.compare(two.created_at, three.created_at) == order.Lt

  let other = fresh_turn()
  assert record(db, event(other, "message", dict.new())) == Ok(Nil)
  let assert Ok([other_event]) = audit.events(db, other)
  assert other_event.sequence == 1

  assert audit.events(db, fresh_turn()) == Ok([])
}

pub fn concurrent_events_get_all_numbers_test() {
  use db <- with_db
  let turn_id = fresh_turn()
  let jobs =
    numbers(20)
    |> list.map(fn(number) { fn() { record_number(db, turn_id, number) } })
  assert list.all(at_once(jobs), result.is_ok)
  let assert Ok(events) = audit.events(db, turn_id)
  assert list.map(events, fn(event) { event.sequence }) == numbers(20)
  let stored =
    events
    |> list.map(fn(event) { numeric_fact(event.event.facts, "number") })
    |> list.sort(int.compare)
  assert stored == numbers(20)
}

pub fn two_events_of_one_transaction_stay_neighbours_test() {
  use db <- with_db
  let turn_id = fresh_turn()
  let jobs =
    numbers(11)
    |> list.map(fn(number) { fn() { record_pair(db, turn_id, number) } })
  assert list.all(at_once(jobs), result.is_ok)
  let assert Ok(events) = audit.events(db, turn_id)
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

pub fn rolled_back_event_leaves_no_gap_test() {
  use db <- with_db
  let turn_id = fresh_turn()
  assert record(db, event(turn_id, "first", dict.new())) == Ok(Nil)
  let rolled_back =
    storage.transaction(db, on_failure: keep, run: fn(tx) {
      use _ <- result.try(audit.record(
        tx,
        event(turn_id, "rolled-back", dict.new()),
      ))
      Error(storage.Unavailable)
    })
  assert rolled_back == Error(storage.Unavailable)
  assert record(db, event(turn_id, "next", dict.new())) == Ok(Nil)
  let assert Ok([first, next]) = audit.events(db, turn_id)
  assert first.sequence == 1
  assert next.sequence == 2
  assert next.event.kind == "next"
}

pub fn changes_are_refused_test() {
  use db <- with_db
  let turn_id = fresh_turn()
  let stored = event(turn_id, "message", one_fact("digest", audit.Code(code)))
  assert record(db, stored) == Ok(Nil)
  let refused = storage.Defect("P0001 raise_exception")
  assert refused_change(db, fn(tx) { sql.change_event(tx, turn_id) }) == refused
  assert refused_change(db, fn(tx) { sql.delete_event(tx, turn_id) }) == refused
  assert refused_change(db, fn(tx) { sql.truncate_events(tx) }) == refused
  // The trigger fires even when the statement touches no row of the turn.
  let empty = fresh_turn()
  assert refused_change(db, fn(tx) { sql.change_event(tx, empty) }) == refused
  assert refused_change(db, fn(tx) { sql.delete_event(tx, empty) }) == refused
  let assert Ok([after]) = audit.events(db, turn_id)
  assert after.event.kind == "message"
  assert after.event.facts == one_fact("digest", audit.Code(code))
}

pub fn prose_is_refused_and_not_stored_test() {
  use db <- with_db
  let turn_id = fresh_turn()
  let prose = "the report says the user asked for the password"
  let refused =
    storage.transaction(db, on_failure: keep, run: fn(tx) {
      audit.record(
        tx,
        event(turn_id, "attempt", one_fact("text", audit.Code(prose))),
      )
    })
  let assert Error(storage.Defect(detail)) = refused
  assert !string.contains(detail, prose)
  assert audit.events(db, turn_id) == Ok([])
}

pub fn nothing_follows_the_final_event_test() {
  use db <- with_db
  let turn_id = fresh_turn()
  assert record_number(db, turn_id, 1) == Ok(Nil)
  assert end(db, turn_id, "end") == Ok(Nil)
  let ended = Error(storage.Constraint("turn_has_ended"))
  assert record_number(db, turn_id, 2) == ended
  assert end(db, turn_id, "second-end") == ended
  let assert Ok(events) = audit.events(db, turn_id)
  assert list.map(events, fn(event) { #(event.sequence, event.event.kind) })
    == [#(1, "number"), #(2, "end")]
  // Money of an admitted request is still recorded, and opens nothing again.
  assert late(db, turn_id) == Ok(Nil)
  assert record_number(db, turn_id, 3) == ended
  let assert Ok([_, _, money]) = audit.events(db, turn_id)
  assert #(money.sequence, money.event.kind) == #(3, "late")
}

pub fn an_end_among_other_writers_is_the_last_event_test() {
  use db <- with_db
  let turn_id = fresh_turn()
  assert record_number(db, turn_id, 0) == Ok(Nil)
  let writers =
    numbers(20)
    |> list.map(fn(number) { fn() { record_number(db, turn_id, number) } })
  let #(before, after) = list.split(writers, 10)
  let results =
    at_once(list.flatten([before, [fn() { end(db, turn_id, "end") }], after]))
  let assert Ok(events) = audit.events(db, turn_id)
  let assert Ok(last) = list.last(events)
  assert last.event.kind == "end"
  // Every accepted event is stored, every other one was refused.
  assert list.count(results, result.is_ok) + 1 == list.length(events)
}

fn end(
  db: pog.Connection,
  turn_id: String,
  kind: String,
) -> Result(Nil, storage.Failure) {
  storage.transaction(db, on_failure: keep, run: fn(tx) {
    audit.record_final(tx, event(turn_id, kind, dict.new()))
  })
}

fn late(db: pog.Connection, turn_id: String) -> Result(Nil, storage.Failure) {
  storage.transaction(db, on_failure: keep, run: fn(tx) {
    audit.record_late(tx, event(turn_id, "late", dict.new()))
  })
}
