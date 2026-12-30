//// A real LISTEN connection and ordinary writers. Only the callbacks come
//// from the listener; the answers always come from independent pool queries.

import audit
import envoy
import gleam/bit_array
import gleam/crypto
import gleam/dict
import gleam/erlang/atom
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{None, Some}
import hub/support
import hub/turn_listener
import pog
import session_sandboxes
import sessions

type Hints {
  Hints(work: Subject(Nil), stop: Subject(Nil), journal: Subject(Nil))
}

fn heard(hint: Subject(Nil)) -> Nil {
  assert process.receive(hint, within: 3000) == Ok(Nil)
}

fn listening(run: fn(Hints) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let hints =
    Hints(process.new_subject(), process.new_subject(), process.new_subject())
  let listener =
    turn_listener.supervised(
      url,
      fn() { process.send(hints.work, Nil) },
      fn() { process.send(hints.stop, Nil) },
      fn() { process.send(hints.journal, Nil) },
    )
  let assert Ok(started) = listener.start()
  // Drain the initial rescan. All three LISTENs are now in effect.
  heard(hints.work)
  heard(hints.stop)
  heard(hints.journal)
  run(hints)
  process.unlink(started.pid)
  process.send_abnormal_exit(started.pid, atom.create("shutdown"))
}

pub fn only_committed_events_wake_journal_readers_test() -> Nil {
  use database <- support.with_database
  use hints <- listening
  let id = support.fresh("journal")
  let event = audit.Event(id, "reply.text", dict.new())
  assert pog.transaction(database, fn(transaction) {
      assert audit.record(transaction, event) == Ok(Nil)
      Error(Nil)
    })
    == Error(pog.TransactionRolledBack(Nil))
  assert audit.positions(database, [id]) == Ok([])
  let assert Ok(Nil) =
    pog.transaction(database, fn(transaction) {
      assert audit.record(transaction, event) == Ok(Nil)
      let final = audit.Event(id, "turn.done", dict.new())
      assert audit.record_final(transaction, final) == Ok(Nil)
      assert process.receive(hints.journal, within: 100) == Error(Nil)
      Ok(Nil)
    })
  heard(hints.journal)
  assert audit.positions(database, [id]) == Ok([audit.position(id, 2, Some(2))])
  assert process.receive(hints.journal, within: 100) == Error(Nil)
}

fn claim(turns: sessions.TurnStore) -> sessions.Claim {
  let assert Ok(result) =
    sessions.claim_turn(
      turns,
      support.fresh("claim"),
      900,
      sessions.without_sandboxes,
    )
  result
}

pub fn one_wakeup_two_claimants_one_live_lease_test() -> Nil {
  use database <- support.with_database
  use other <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  use hints <- listening
  let session = support.fresh("session")
  let results = process.new_subject()
  let ready = process.new_subject()
  let compete = fn(turns) {
    process.spawn(fn() {
      let go = process.new_subject()
      process.send(ready, go)
      heard(go)
      process.send(results, claim(turns))
    })
  }
  compete(context.turns)
  compete(sessions.postgres_turns(other))
  let assert Ok(first) = process.receive(ready, within: 3000)
  let assert Ok(second) = process.receive(ready, within: 3000)
  let assert #(202, _) = support.message(context, session, "question")
  heard(hints.work)
  process.send(first, Nil)
  process.send(second, Nil)
  let assert Ok(a) = process.receive(results, within: 3000)
  let assert Ok(b) = process.receive(results, within: 3000)
  let assert [sessions.Claimed(turn, owner, "question", 1, "")] =
    list.filter([a, b], fn(result) { result != sessions.NothingToClaim })
  assert owner == session
  assert sessions.stop_turn(context.turns, session, turn)
    == Ok(sessions.StopAsked)
  heard(hints.stop)
  assert sessions.renew_claim(context.turns, turn, 1, 900)
    == Error(sessions.TurnStopped)
  assert sessions.confirm_stop(context.turns, turn, 1)
    == Ok(sessions.StopConfirmed)
}

pub fn release_answer_and_next_opening_each_wake_claimants_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let session = support.fresh("session")
  let turn = support.claimed(context, session).id
  use hints <- listening
  assert sessions.release_claim(database, turn, 1) == Ok(Nil)
  heard(hints.work)
  let assert sessions.Claimed(reclaimed, _, _, 2, _) = claim(context.turns)
  assert reclaimed == turn
  let assert Ok(Nil) =
    pog.transaction(database, fn(transaction) {
      sessions.wait_claim(transaction, turn, 2, Some("2999-01-01T00:00:00Z"))
    })
  assert claim(context.turns) == sessions.NothingToClaim
  assert process.receive(hints.work, within: 100) == Error(Nil)
  let messages = sessions.postgres(database)
  assert sessions.accept_message(messages, session, "next", "later", "local")
    == Ok(sessions.Accepted(2))
  heard(hints.work)
  assert claim(context.turns) == sessions.NothingToClaim
  let assert Ok(Nil) =
    pog.transaction(database, fn(transaction) {
      sessions.wake_turn(transaction, session, turn)
    })
  heard(hints.work)
  let assert sessions.Claimed(awake, _, _, 3, _) = claim(context.turns)
  assert awake == turn
  assert sessions.complete_turn(context.turns, turn, 3, "answer", "")
    == Ok(sessions.Completed)
  heard(hints.work)
  let assert sessions.Claimed(next, owner, "later", 1, _) = claim(context.turns)
  assert owner == session && next != turn
  assert sessions.complete_turn(context.turns, next, 1, "second", "")
    == Ok(sessions.Completed)
}

pub fn finishing_an_operation_releases_the_next_turn_on_its_disk_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let turns = context.turns
  let messages = sessions.postgres(database)
  let name = support.fresh("disk")
  let session = support.fresh("session")
  let turn = support.fresh("turn")
  let take = fn() {
    sessions.claim_turn(
      turns,
      support.fresh("claim"),
      900,
      sessions.with_sandboxes,
    )
  }
  assert sessions.accept_message(messages, session, "ask", "task", name)
    == Ok(sessions.Accepted(1))
  assert sessions.open_turn(turns, turn, session, 1)
    == Ok(sessions.Opened(turn))
  assert take() == Ok(sessions.Claimed(turn, session, "task", 1, name))
  let operation = crypto.strong_random_bytes(16) |> bit_array.base16_encode
  assert session_sandboxes.admit(
      database,
      operation,
      name,
      "command",
      turn,
      session,
      1,
      fn(_, _) { Ok(Nil) },
    )
    == Ok(sessions.operation_changed)
  assert sessions.accept_message(messages, session, "edit", "retry", name)
    == Ok(sessions.Accepted(2))
  use hints <- listening
  assert sessions.fail_turn(turns, turn, 1, "failed") == Ok(sessions.TurnFailed)
  heard(hints.work)
  assert take() == Ok(sessions.NothingToClaim)
  assert session_sandboxes.finish(database, operation)
    == Ok(sessions.operation_changed)
  heard(hints.work)
  let assert Ok(sessions.Claimed(next, owner, "retry", 1, disk)) = take()
  assert owner == session && disk == name
  assert sessions.complete_turn(turns, next, 1, "answer", "")
    == Ok(sessions.Completed)
}
