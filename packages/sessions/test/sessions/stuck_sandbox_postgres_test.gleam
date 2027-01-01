//// An operation whose end nobody reports keeps its sandbox until the hub has
//// stopped that, seen by the turn that waits for the sandbox.

import gleam/bit_array
import gleam/crypto
import gleam/erlang/process
import gleam/option.{None, Some}
import pog
import session_sandboxes
import sessions
import sessions/forced_end/sql as forced
import sessions/sandbox_operation/sql as operations
import sessions/support
import storage

/// Longer ago than the young operations of a test and not so long as the aged.
const limit_seconds = 900

type Box {
  Box(
    database: pog.Connection,
    turns: sessions.TurnStore,
    name: String,
    turn: String,
    session: String,
  )
}

/// A claimed turn, and another one that waits for the same sandbox.
fn claimed(run: fn(Box, sessions.Claim) -> Nil) -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let assert Ok(_) = session_sandboxes.finish_all(database)
  let name = support.fresh("sandbox")
  let open = fn() {
    let id = support.fresh("session")
    let sequence = support.message_in(messages, id, name, "task")
    #(id, support.open_turn(turns, id, sequence))
  }
  let #(session, turn) = open()
  assert claim(turns) == Ok(sessions.Claimed(turn, session, "task", 1, name))
  let #(other, next) = open()
  run(
    Box(database:, turns:, name:, turn:, session:),
    sessions.Claimed(next, other, "task", 1, name),
  )
}

fn claim(
  turns: sessions.TurnStore,
) -> Result(sessions.Claim, sessions.Refusal) {
  let key = support.fresh("engine")
  sessions.claim_turn(turns, key, 60, sessions.with_sandboxes)
}

fn admit(
  box: Box,
  number: Int,
) -> #(String, Result(sessions.OperationChange, storage.Failure)) {
  let id = crypto.strong_random_bytes(16) |> bit_array.base16_encode
  let admitted =
    session_sandboxes.admit(
      box.database,
      id,
      box.name,
      "command",
      box.turn,
      box.session,
      number,
      fn(_, _) { Ok(Nil) },
    )
  #(id, admitted)
}

/// A command that was admitted an hour ago and not finished.
fn lost(box: Box) -> String {
  let #(id, admitted) = admit(box, 1)
  assert admitted == Ok(sessions.operation_changed)
  let assert Ok(aged) = forced.age_operation(box.database, id)
  assert aged.count == 1
  id
}

fn fail(box: Box) -> Nil {
  assert sessions.fail_turn(box.turns, box.turn, 1, "failed")
    == Ok(sessions.TurnFailed)
}

pub fn the_next_turn_is_claimed_once_a_stuck_sandbox_was_stopped_test() -> Nil {
  use box, next <- claimed
  let command = lost(box)
  fail(box)
  assert claim(box.turns) == Ok(sessions.NothingToClaim)

  let assert Ok(Some(stuck)) =
    session_sandboxes.take_stuck(box.database, limit_seconds)
  assert #(stuck.name, stuck.turn_id, stuck.session_id)
    == #(box.name, box.turn, box.session)
  assert session_sandboxes.take_stuck(box.database, limit_seconds) == Ok(None)
  // A late end must not let a turn in that the stop would then interrupt.
  assert session_sandboxes.finish(box.database, command)
    == Ok(sessions.operation_changed)
  assert claim(box.turns) == Ok(sessions.NothingToClaim)

  let noted = process.new_subject()
  let note = fn(_) { Ok(process.send(noted, Nil)) }
  assert stuck.close(note) == Ok(Nil)
  assert stuck.close(note) == Ok(Nil)
  assert process.receive(noted, 0) == Ok(Nil)
  assert process.receive(noted, 0) == Error(Nil)
  assert claim(box.turns) == Ok(next)
}

pub fn closing_ends_the_operations_that_were_open_at_the_take_test() -> Nil {
  use box, next <- claimed
  let _ = lost(box)
  let _ = lost(box)
  fail(box)
  let assert Ok(Some(stuck)) =
    session_sandboxes.take_stuck(box.database, limit_seconds)
  assert stuck.close(fn(_) { Ok(Nil) }) == Ok(Nil)
  assert claim(box.turns) == Ok(next)
}

pub fn each_of_two_stops_keeps_the_sandbox_until_it_is_done_test() -> Nil {
  use box, next <- claimed
  let _ = lost(box)
  fail(box)
  // While one hub takes the sandbox, another that does not see that yet does
  // so too.
  let reply = process.new_subject()
  let assert Ok(first) =
    storage.transaction(box.database, fn(_) { Nil }, fn(transaction) {
      let assert Ok(first) = operations.take_stuck(transaction, limit_seconds)
      process.spawn(fn() {
        session_sandboxes.take_stuck(box.database, limit_seconds)
        |> process.send(reply, _)
      })
      assert process.receive(reply, within: 100) == Error(Nil)
      Ok(first)
    })
  let assert [first] = first.rows
  let assert Ok(Ok(Some(second))) = process.receive(reply, within: 5000)
  assert second.close(fn(_) { Ok(Nil) }) == Ok(Nil)
  assert claim(box.turns) == Ok(sessions.NothingToClaim)
  let assert Ok(closed) =
    operations.close_stuck(box.database, first.operation_id, limit_seconds)
  assert closed.count == 1
  assert claim(box.turns) == Ok(next)
}

pub fn a_young_operation_keeps_the_sandbox_from_being_taken_test() -> Nil {
  use box, _ <- claimed
  let _ = lost(box)
  let #(young, admitted) = admit(box, 1)
  assert admitted == Ok(sessions.operation_changed)
  fail(box)
  assert session_sandboxes.take_stuck(box.database, limit_seconds) == Ok(None)
  let assert Ok(_) = session_sandboxes.finish(box.database, young)
  let assert Ok(Some(_)) =
    session_sandboxes.take_stuck(box.database, limit_seconds)
  Nil
}

pub fn a_turn_keeps_its_sandbox_while_its_claim_lives_test() -> Nil {
  use box, _ <- claimed
  let _ = lost(box)
  assert session_sandboxes.take_stuck(box.database, limit_seconds) == Ok(None)

  // Another engine goes on with the turn, but may run nothing beside the old
  // command.
  let assert Ok(_) = forced.expire_lease(box.database, box.turn)
  assert claim(box.turns)
    == Ok(sessions.Claimed(box.turn, box.session, "task", 2, box.name))
  let assert Ok(Some(stuck)) =
    session_sandboxes.take_stuck(box.database, limit_seconds)
  assert admit(box, 2).1 == Ok(sessions.operation_unchanged)
  assert stuck.close(fn(_) { Ok(Nil) }) == Ok(Nil)
  assert admit(box, 2).1 == Ok(sessions.operation_changed)
}

pub fn a_turn_that_waits_for_a_person_runs_nothing_test() -> Nil {
  use box, next <- claimed
  let _ = lost(box)
  let assert Ok(_) =
    pog.transaction(box.database, fn(transaction) {
      sessions.wait_claim(
        transaction,
        box.turn,
        1,
        Some("2999-01-01T00:00:00Z"),
      )
    })
  assert claim(box.turns) == Ok(sessions.NothingToClaim)
  let assert Ok(Some(stuck)) =
    session_sandboxes.take_stuck(box.database, limit_seconds)
  assert stuck.close(fn(_) { Ok(Nil) }) == Ok(Nil)
  assert claim(box.turns) == Ok(next)
}
