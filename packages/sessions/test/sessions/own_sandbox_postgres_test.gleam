//// Every session works in the sandbox of its first message.

import gleam/option.{Some}
import pog
import session_sandboxes
import sessions
import sessions/forced_end/sql as forced
import sessions/support

fn open(
  turns: sessions.TurnStore,
  messages: sessions.MessageStore,
) -> #(String, String, String) {
  let id = support.fresh("session")
  let name = support.fresh("sandbox")
  #(id, open_in(turns, messages, id, name), name)
}

fn open_in(
  turns: sessions.TurnStore,
  messages: sessions.MessageStore,
  id: String,
  name: String,
) -> String {
  let sequence = support.message_in(messages, id, name, "task")
  support.open_turn(turns, id, sequence)
}

fn claim(
  turns: sessions.TurnStore,
  key: String,
) -> Result(sessions.Claim, sessions.Refusal) {
  sessions.claim_turn(turns, key, 60, sessions.with_sandboxes)
}

fn next(turns: sessions.TurnStore) -> Result(sessions.Claim, sessions.Refusal) {
  claim(turns, support.fresh("claim"))
}

pub fn two_sandboxes_run_turns_at_the_same_time_test() -> Nil {
  use turns, messages, _ <- support.with_turns
  support.drain(turns, 1)
  let #(a, first, one) = open(turns, messages)
  let #(b, second, two) = open(turns, messages)
  assert next(turns) == Ok(sessions.Claimed(first, a, "task", 1, one))
  assert next(turns) == Ok(sessions.Claimed(second, b, "task", 1, two))
  assert support.state(turns, a) == sessions.Running
  assert support.state(turns, b) == sessions.Running
}

pub fn a_busy_sandbox_holds_back_only_its_own_turns_test() -> Nil {
  use turns, messages, _ <- support.with_turns
  support.drain(turns, 1)
  let #(a, first, one) = open(turns, messages)
  assert next(turns) == Ok(sessions.Claimed(first, a, "task", 1, one))
  support.crowd(turns, messages, one)
  // The older waiting turn needs the busy sandbox.
  let c = support.fresh("session")
  let held = open_in(turns, messages, c, one)
  let #(b, second, two) = open(turns, messages)
  assert next(turns) == Ok(sessions.Claimed(second, b, "task", 1, two))
  assert next(turns) == Ok(sessions.NothingToClaim)
  let assert Ok(_) = sessions.fail_turn(turns, first, 1, "failed")
  assert next(turns) == Ok(sessions.Claimed(held, c, "task", 1, one))
}

pub fn an_open_operation_blocks_only_its_sandbox_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let #(a, first, one) = open(turns, messages)
  assert next(turns) == Ok(sessions.Claimed(first, a, "task", 1, one))
  let operation = support.operation()
  assert session_sandboxes.admit(
      database,
      operation,
      one,
      "command",
      first,
      a,
      1,
      fn(_, _) { Ok(Nil) },
    )
    == Ok(sessions.operation_changed)
  let assert Ok(_) = sessions.fail_turn(turns, first, 1, "failed")
  let c = support.fresh("session")
  let held = open_in(turns, messages, c, one)
  let #(b, second, two) = open(turns, messages)
  assert next(turns) == Ok(sessions.Claimed(second, b, "task", 1, two))
  assert next(turns) == Ok(sessions.NothingToClaim)
  assert session_sandboxes.finish(database, operation)
    == Ok(sessions.operation_changed)
  assert next(turns) == Ok(sessions.Claimed(held, c, "task", 1, one))
}

pub fn a_replay_returns_the_same_turn_and_name_test() -> Nil {
  use turns, messages, _ <- support.with_turns
  support.drain(turns, 1)
  let #(a, first, one) = open(turns, messages)
  let key = support.fresh("claim")
  let claimed = Ok(sessions.Claimed(first, a, "task", 1, one))
  assert claim(turns, key) == claimed
  assert claim(turns, key) == claimed
  assert sessions.claim_turn(turns, key, 60, sessions.without_sandboxes)
    == Error(sessions.ClaimFinished)
}

pub fn a_claim_without_a_sandbox_is_replayed_without_one_test() -> Nil {
  use turns, messages, _ <- support.with_turns
  support.drain(turns, 1)
  let #(a, first, _) = open(turns, messages)
  let key = support.fresh("claim")
  let claimed = Ok(sessions.Claimed(first, a, "task", 1, ""))
  assert sessions.claim_turn(turns, key, 60, sessions.without_sandboxes)
    == claimed
  assert claim(turns, key) == claimed
  assert sessions.claim_turn(turns, key, 60, sessions.without_sandboxes)
    == claimed
  // Its lease must not end while the other tests claim turns.
  let assert Ok(_) = sessions.fail_turn(turns, first, 1, "failed")
  Nil
}

/// Sandboxes were switched on while two turns ran without one. Both go on as
/// they began, and neither holds back the other.
pub fn a_turn_without_a_sandbox_goes_on_without_one_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let #(a, first, one) = open(turns, messages)
  let #(b, second, _) = open(turns, messages)
  let without = fn() {
    sessions.claim_turn(
      turns,
      support.fresh("claim"),
      60,
      sessions.without_sandboxes,
    )
  }
  assert without() == Ok(sessions.Claimed(first, a, "task", 1, ""))
  assert without() == Ok(sessions.Claimed(second, b, "task", 1, ""))
  assert next(turns) == Ok(sessions.NothingToClaim)

  assert sessions.release_claim(database, first, 1) == Ok(Nil)
  assert next(turns) == Ok(sessions.Claimed(first, a, "task", 2, ""))
  let assert Ok(_) = forced.expire_lease(database, second)
  assert next(turns) == Ok(sessions.Claimed(second, b, "task", 2, ""))
  let assert Ok(_) = sessions.fail_turn(turns, second, 2, "failed")

  // The next turn of the session works in the sandbox of the session.
  let _ = support.message_in(messages, a, one, "more")
  let assert Ok(_) = sessions.fail_turn(turns, first, 2, "failed")
  let assert Ok(sessions.Claimed(session_id:, sandbox_name:, ..)) = next(turns)
  assert #(session_id, sandbox_name) == #(a, one)
}

/// An older turn began in a sandbox and `put_down` ended its claim. Without
/// sandboxes it is left alone and holds back no newer turn.
fn left_until_there_are_sandboxes(
  put_down: fn(pog.Connection, String) -> Nil,
) -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let #(a, first, one) = open(turns, messages)
  assert next(turns) == Ok(sessions.Claimed(first, a, "task", 1, one))
  put_down(database, first)
  let #(b, second, _) = open(turns, messages)
  let without = fn() {
    sessions.claim_turn(
      turns,
      support.fresh("claim"),
      600,
      sessions.without_sandboxes,
    )
  }
  assert without() == Ok(sessions.Claimed(second, b, "task", 1, ""))
  assert without() == Ok(sessions.NothingToClaim)
  assert next(turns) == Ok(sessions.Claimed(first, a, "task", 2, one))
  // Their leases must not end while the other tests claim turns.
  let assert Ok(_) = sessions.fail_turn(turns, first, 2, "failed")
  let assert Ok(_) = sessions.fail_turn(turns, second, 1, "failed")
  Nil
}

pub fn a_released_turn_with_a_sandbox_waits_while_there_are_none_test() -> Nil {
  use database, turn <- left_until_there_are_sandboxes
  assert sessions.release_claim(database, turn, 1) == Ok(Nil)
}

/// A turn that waits for a person gives up its sandbox, but it began in one.
pub fn a_turn_that_waited_for_a_person_does_not_lose_its_sandbox_test() -> Nil {
  use database, turn <- left_until_there_are_sandboxes
  let assert Ok(_) =
    pog.transaction(database, fn(transaction) {
      sessions.wait_claim(transaction, turn, 1, Some("2000-01-01T00:00:00Z"))
    })
  Nil
}

pub fn a_turn_taken_over_keeps_its_name_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let #(a, first, one) = open(turns, messages)
  assert next(turns) == Ok(sessions.Claimed(first, a, "task", 1, one))
  let assert Ok(_) = forced.expire_lease(database, first)
  assert next(turns) == Ok(sessions.Claimed(first, a, "task", 2, one))
}

pub fn a_session_keeps_its_first_name_test() -> Nil {
  use turns, messages, _ <- support.with_turns
  support.drain(turns, 1)
  let #(a, first, one) = open(turns, messages)
  assert next(turns) == Ok(sessions.Claimed(first, a, "task", 1, one))
  let _ = support.message_in(messages, a, "another", "more")
  let assert Ok(_) = sessions.fail_turn(turns, first, 1, "failed")
  let assert Ok(sessions.Claimed(session_id:, sandbox_name:, ..)) = next(turns)
  assert #(session_id, sandbox_name) == #(a, one)
}

pub fn an_invalid_sandbox_name_is_not_stored_test() -> Nil {
  use turns, messages, _ <- support.with_turns
  let id = support.fresh("session")
  assert sessions.accept_message(messages, id, "r-1", "task", "")
    == Error(sessions.InvalidSandboxName)
  assert sessions.read_session(turns, id) == Error(sessions.UnknownSession)
}

pub fn a_turn_keeps_the_sandbox_of_its_first_claim_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let #(a, first, one) = open(turns, messages)
  assert next(turns) == Ok(sessions.Claimed(first, a, "task", 1, one))
  let assert Ok(_) =
    forced.rename_session(database, a, support.fresh("sandbox"))
  let assert Ok(_) = forced.expire_lease(database, first)
  assert next(turns) == Ok(sessions.Claimed(first, a, "task", 2, one))
}

/// An engine from before the sandbox names could only have held the local one.
pub fn a_claim_without_a_name_holds_the_local_sandbox_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let assert Ok(_) = forced.end_local_turns(database)
  let old = support.fresh("session")
  let first = open_in(turns, messages, old, "local")
  assert next(turns) == Ok(sessions.Claimed(first, old, "task", 1, "local"))
  let assert Ok(_) = forced.forget_sandbox(database, first)

  // The older waiting turn needs the local sandbox.
  let a = support.fresh("session")
  let held = open_in(turns, messages, a, "local")
  let #(b, second, two) = open(turns, messages)
  assert next(turns) == Ok(sessions.Claimed(second, b, "task", 1, two))
  assert next(turns) == Ok(sessions.NothingToClaim)
  let assert Ok(_) = sessions.fail_turn(turns, first, 1, "failed")
  assert next(turns) == Ok(sessions.Claimed(held, a, "task", 1, "local"))
  let assert Ok(_) = sessions.fail_turn(turns, held, 1, "failed")
  Nil
}
