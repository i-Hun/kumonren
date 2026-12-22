//// Shared setup and helpers of the PostgreSQL tests.

import audit
import envoy
import gleam/dict
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import pog
import sessions
import storage

pub fn with_turns(
  run: fn(sessions.TurnStore, sessions.MessageStore, pog.Connection) -> Nil,
) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, 10)
  let assert Ok(started) = pog.start(config)
  run(
    sessions.postgres_turns(started.data),
    sessions.postgres(started.data),
    started.data,
  )
  // Without this every test keeps its connections until the module ends, and
  // PostgreSQL runs out of them.
  process.send_exit(started.pid)
}

pub fn fresh(prefix: String) -> String {
  prefix <> int.to_string(int.random(1_000_000_000))
}

pub fn ids(prefix: String, count: Int) -> List(String) {
  int.range(from: 1, to: count + 1, with: [], run: list.prepend)
  |> list.reverse
  |> list.map(fn(number) { fresh(prefix) <> "-" <> int.to_string(number) })
}

pub fn message(
  messages: sessions.MessageStore,
  session_id: String,
  text: String,
) -> Int {
  let assert Ok(sessions.Accepted(sequence:)) =
    sessions.accept_message(
      messages,
      session_id:,
      request_key: fresh("request"),
      text:,
    )
  sequence
}

/// Opens a turn and returns its id. The message must exist.
pub fn open_turn(
  turns: sessions.TurnStore,
  session_id: String,
  sequence: Int,
) -> String {
  let turn_id = fresh("turn")
  let assert Ok(sessions.Opened(turn_id:)) =
    sessions.open_turn(turns, turn_id:, session_id:, message_sequence: sequence)
  turn_id
}

/// Opens a message and claims it, so the turn is running and claimed. The turn
/// is new, so the number of its claim is 1.
pub fn claimed_turn(
  turns: sessions.TurnStore,
  messages: sessions.MessageStore,
  session_id: String,
  question: String,
) -> String {
  let sequence = message(messages, session_id, question)
  let turn_id = open_turn(turns, session_id, sequence)
  let assert Ok(sessions.Claimed(turn_id: claimed, ..)) =
    sessions.claim_turn(turns, claim_key: fresh("worker"), lease_seconds: 60)
  assert claimed == turn_id
  turn_id
}

/// Claims the only waiting turn for one second. It is the first claim.
pub fn claimed_briefly(
  turns: sessions.TurnStore,
  messages: sessions.MessageStore,
  session_id: String,
) -> String {
  let sequence = message(messages, session_id, "the question")
  let turn_id = open_turn(turns, session_id, sequence)
  let assert Ok(sessions.Claimed(turn_id: claimed, claim_number: 1, ..)) =
    sessions.claim_turn(turns, claim_key: fresh("worker"), lease_seconds: 1)
  assert claimed == turn_id
  turn_id
}

pub fn wait_for_the_end_of_a_short_lease() -> Nil {
  process.sleep(1100)
}

/// Ends every turn whose engine must stop and is silent.
pub fn close_all(turns: sessions.TurnStore) -> Nil {
  case sessions.close_stopped(turns) {
    Ok(Some(_)) -> close_all(turns)
    other -> {
      assert other == Ok(None)
      Nil
    }
  }
}

pub fn state(turns: sessions.TurnStore, session_id: String) -> sessions.State {
  let assert Ok([sessions.Entry(turn: Some(turn), ..)]) =
    sessions.read_session(turns, session_id:)
  turn.state
}

/// Claims the turns left by other tests, each with its own key, until none
/// waits. A test then starts from a known waiting queue. The long lease keeps
/// them away from the test.
pub fn drain(turns: sessions.TurnStore, attempt: Int) -> Nil {
  let key = fresh("drain") <> "-" <> int.to_string(attempt)
  case sessions.claim_turn(turns, claim_key: key, lease_seconds: 3600) {
    Ok(sessions.Claimed(..)) -> drain(turns, attempt + 1)
    _ -> Nil
  }
}

/// Runs every job at the same time and returns all results.
pub fn at_once(jobs: List(fn() -> a)) -> List(a) {
  let inbox: Subject(a) = process.new_subject()
  list.each(jobs, fn(job) { process.spawn(fn() { process.send(inbox, job()) }) })
  list.map(jobs, fn(_) {
    let assert Ok(value) = process.receive(inbox, within: 10_000)
    value
  })
}

pub fn events(db: pog.Connection, turn_id: String) -> List(audit.Recorded) {
  let assert Ok(events) = audit.events(db, turn_id)
  events
}

pub fn kinds(events: List(audit.Recorded)) -> List(String) {
  list.map(events, fn(event) { event.event.kind })
}

pub fn code_fact(event: audit.Recorded, name: String) -> Result(String, Nil) {
  case dict_get(event, name) {
    Ok(audit.Code(value)) -> Ok(value)
    _ -> Error(Nil)
  }
}

pub fn number_fact(event: audit.Recorded, name: String) -> Result(Int, Nil) {
  case dict_get(event, name) {
    Ok(audit.Number(value)) -> Ok(value)
    _ -> Error(Nil)
  }
}

fn dict_get(event: audit.Recorded, name: String) -> Result(audit.Fact, Nil) {
  dict.get(event.event.facts, name)
}

pub fn entry_at(
  entries: List(sessions.Entry),
  sequence: Int,
) -> Result(sessions.Entry, Nil) {
  list.find(entries, fn(entry) { entry.sequence == sequence })
}

/// An event of another module that reaches the journal of the turn.
pub fn add_event(
  db: pog.Connection,
  turn_id: String,
) -> Result(Nil, storage.Failure) {
  storage.transaction(db, on_failure: fn(failure) { failure }, run: fn(tx) {
    audit.record(tx, audit.Event(turn_id:, kind: "step", facts: dict.new()))
  })
}
