//// Shared setup and helpers of the PostgreSQL tests.

import audit
import envoy
import gleam/bit_array
import gleam/crypto
import gleam/dict
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import pog
import sessions
import sessions/domain
import sessions/lock_holder/sql as locks
import storage

/// A real connection handle with no pool, for validation before any I/O.
pub fn offline() -> pog.Connection {
  pog.named_connection(process.new_name("offline"))
}

pub fn with_turns(
  run: fn(sessions.TurnStore, sessions.MessageStore, pog.Connection) -> Nil,
) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, 10)
  let assert Ok(started) = pog.start(config)
  // Turns are one queue for the whole database. A turn an earlier test left
  // behind becomes claimable when its lease ends, even in the middle of this
  // test, so each test starts without any.
  let assert Ok(_) =
    pog.query("truncate sessions.turn cascade") |> pog.execute(started.data)
  run(
    sessions.postgres_turns(started.data),
    sessions.postgres(started.data),
    started.data,
  )
  // Without this every test keeps its connections until the module ends, and
  // PostgreSQL runs out of them.
  process.send_exit(started.pid)
}

/// A live pool that cannot provide a connection.
pub fn with_unavailable(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) =
    storage.pool(process.new_name("unavailable_pool"), url, 0)
  let assert Ok(started) =
    config
    |> pog.queue_target(50)
    |> pog.queue_interval(50)
    |> pog.start
  run(started.data)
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
  message_in(messages, session_id, "local", text)
}

/// A message of a person whose sandbox has this name.
pub fn message_in(
  messages: sessions.MessageStore,
  session_id: String,
  sandbox_name: String,
  text: String,
) -> Int {
  let assert Ok(sessions.Accepted(sequence:)) =
    sessions.accept_message(
      messages,
      session_id:,
      request_key: fresh("request"),
      text:,
      sandbox_name:,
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
    sessions.claim_turn(turns, fresh("worker"), 60, sessions.without_sandboxes)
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
    sessions.claim_turn(turns, fresh("worker"), 1, sessions.without_sandboxes)
  assert claimed == turn_id
  turn_id
}

pub fn wait_for_the_end_of_a_short_lease() -> Nil {
  process.sleep(1100)
}

/// Waits, for a bounded number of attempts, until PostgreSQL sees one query
/// blocked by this transaction.
pub fn await_waiter(transaction: pog.Connection, attempts: Int) -> Nil {
  let assert Ok(waiters) = locks.waiting_on_us(transaction)
  case waiters.rows {
    [] if attempts > 0 -> {
      process.sleep(10)
      await_waiter(transaction, attempts - 1)
    }
    _ -> {
      assert waiters.count == 1
    }
  }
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
  drain_of(turns, sessions.with_sandboxes, attempt)
  drain_of(turns, sessions.without_sandboxes, attempt)
}

fn drain_of(
  turns: sessions.TurnStore,
  sandboxes: sessions.Sandboxes,
  attempt: Int,
) -> Nil {
  let key = fresh("drain") <> "-" <> int.to_string(attempt)
  case sessions.claim_turn(turns, key, 3600, sandboxes) {
    Ok(sessions.Claimed(..)) -> drain_of(turns, sandboxes, attempt + 1)
    Ok(sessions.NothingToClaim) | Error(_) -> Nil
  }
}

/// Fills the places beside the busy sandbox of this name, so that the next new
/// conversation of the person waits for it. Nothing else may be waiting.
pub fn crowd(
  turns: sessions.TurnStore,
  messages: sessions.MessageStore,
  sandbox_name: String,
) -> Nil {
  use session_id <- list.each(ids("beside", domain.turns_per_person - 1))
  let sequence = message_in(messages, session_id, sandbox_name, "beside")
  let turn_id = open_turn(turns, session_id, sequence)
  let name = domain.turn_sandbox_name(turn_id)
  assert sessions.claim_turn(turns, fresh("claim"), 3600, domain.WithSandboxes)
    == Ok(sessions.Claimed(turn_id, session_id, "beside", 1, name))
}

/// A new id of a sandbox operation.
pub fn operation() -> String {
  crypto.strong_random_bytes(16)
  |> bit_array.base16_encode
  |> string.lowercase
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

pub fn events(
  database: pog.Connection,
  turn_id: String,
) -> List(audit.Recorded) {
  let assert Ok(events) = audit.events(database, turn_id)
  events
}

pub fn kinds(events: List(audit.Recorded)) -> List(String) {
  list.map(events, fn(event) { event.event.kind })
}

/// Why an event has no such fact.
pub type NoFact {
  FactMissing(name: String)
  FactOfOtherKind(name: String)
}

pub fn code_fact(
  event: audit.Recorded,
  name: String,
) -> Result(String, NoFact) {
  use fact <- result.try(dict_get(event, name))
  case fact {
    audit.Code(value) -> Ok(value)
    audit.Number(_) -> Error(FactOfOtherKind(name))
  }
}

pub fn number_fact(event: audit.Recorded, name: String) -> Result(Int, NoFact) {
  use fact <- result.try(dict_get(event, name))
  case fact {
    audit.Number(value) -> Ok(value)
    audit.Code(_) -> Error(FactOfOtherKind(name))
  }
}

fn dict_get(event: audit.Recorded, name: String) -> Result(audit.Fact, NoFact) {
  dict.get(event.event.facts, name) |> result.replace_error(FactMissing(name))
}

pub type NoEntry {
  NoEntry(sequence: Int)
}

pub fn entry_at(
  entries: List(sessions.Entry),
  sequence: Int,
) -> Result(sessions.Entry, NoEntry) {
  list.find(entries, fn(entry) { entry.sequence == sequence })
  |> result.replace_error(NoEntry(sequence))
}

/// An event of another module that reaches the journal of the turn.
pub fn add_event(
  database: pog.Connection,
  turn_id: String,
) -> Result(Nil, storage.Failure) {
  storage.transaction(
    database,
    on_failure: fn(failure) { failure },
    run: fn(transaction) {
      audit.record(
        transaction,
        audit.Event(turn_id:, kind: "step", facts: dict.new()),
      )
    },
  )
}

/// An id of a sandbox operation: 32 hexadecimal characters.
pub fn operation_id() -> String {
  crypto.strong_random_bytes(16)
  |> bit_array.base16_encode
  |> string.lowercase
}
