import delegation
import envoy
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import pog
import storage

fn with_db(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, 4)
  let assert Ok(started) = pog.start(config)
  run(started.data)
  // Each test would keep its connections, and PostgreSQL runs out of them.
  process.send_exit(started.pid)
}

fn fresh(prefix: String) -> String {
  prefix <> "-" <> int.to_string(int.random(1_000_000_000))
}

fn new(turn: String, wait_seconds: Int) -> delegation.New {
  delegation.New(
    lead_turn_id: turn,
    lead_session_id: "lead-" <> turn,
    person: "ann",
    team: "sales",
    digest: "digest",
    lead_agent: "",
    wait_seconds:,
  )
}

fn parts(turn: String) -> List(delegation.Part) {
  use position <- list.map([0, 1])
  let task_id = delegation.task_id(turn, position)
  delegation.Part(
    position:,
    task_id:,
    session_id: "session-" <> task_id,
    title: "Part " <> int.to_string(position),
  )
}

fn added(db: pog.Connection, turn: String) -> delegation.Split {
  let assert Ok(split) = delegation.add(db, new(turn, 600), parts(turn))
  split
}

pub fn a_turn_splits_once_test() -> Nil {
  use db <- with_db
  let turn = fresh("turn")
  let split = added(db, turn)
  assert split.parts == parts(turn)
  assert !split.closed
  assert !split.expired
  // A repeat finds the split and keeps its deadline.
  assert delegation.add(db, new(turn, 6000), parts(turn)) == Ok(split)
  let other = delegation.New(..new(turn, 600), digest: "other")
  assert delegation.add(db, other, parts(turn)) == Error(delegation.OtherSplit)
  assert delegation.find(db, turn) == Ok(Some(split))
}

pub fn of_two_splits_at_the_same_time_one_wins_test() -> Nil {
  use db <- with_db
  let turn = fresh("turn")
  let results = process.new_subject()
  list.each(["first", "second"], fn(digest) {
    let _ =
      process.spawn(fn() {
        let new = delegation.New(..new(turn, 600), digest:)
        process.send(results, delegation.add(db, new, parts(turn)))
      })
    Nil
  })
  let assert Ok(one) = process.receive(results, 5000)
  let assert Ok(two) = process.receive(results, 5000)
  let refused = Error(delegation.OtherSplit)
  assert { one == refused } != { two == refused }
}

pub fn a_conversation_knows_the_split_it_works_for_test() -> Nil {
  use db <- with_db
  let turn = fresh("turn")
  let split = added(db, turn)
  let assert [_, second] = split.parts
  assert delegation.of_part(db, second.session_id) == Ok(Some(split))
  assert delegation.of_part(db, split.lead_session_id) == Ok(None)
}

pub fn a_closed_split_is_not_open_and_stays_as_it_was_test() -> Nil {
  use db <- with_db
  let turn = fresh("turn")
  let split = added(db, turn)
  let is_open = fn() {
    let assert Ok(open) = delegation.open(db)
    list.any(open, fn(found) { found.lead_turn_id == turn })
  }
  assert is_open()
  assert delegation.open_deadline(db, turn) == Ok(Some(split.deadline))
  assert delegation.close(db, turn) == Ok(Nil)
  assert delegation.close(db, turn) == Ok(Nil)
  assert !is_open()
  assert delegation.open_deadline(db, turn) == Ok(None)
  let assert Ok(Some(closed)) = delegation.find(db, turn)
  assert closed.closed
  // It was closed in time, so it never counts as expired.
  assert !closed.expired
}

pub fn the_clock_of_the_database_ends_a_split_test() -> Nil {
  use db <- with_db
  let turn = fresh("turn")
  let assert Ok(split) = delegation.add(db, new(turn, 1), parts(turn))
  assert !split.expired
  process.sleep(1100)
  let assert Ok(Some(late)) = delegation.find(db, turn)
  assert late.expired
}
