//// Every session works in the sandbox of its first message.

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
  sessions.claim_turn(turns, key, 60, True)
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
  use turns, messages, db <- support.with_turns
  support.drain(turns, 1)
  let #(a, first, one) = open(turns, messages)
  assert next(turns) == Ok(sessions.Claimed(first, a, "task", 1, one))
  let operation = support.operation()
  assert sessions.sandbox_operations.admit(
      db,
      operation,
      one,
      "command",
      first,
      a,
      1,
      fn(_, _) { Ok(Nil) },
    )
    == Ok(True)
  let assert Ok(_) = sessions.fail_turn(turns, first, 1, "failed")
  let c = support.fresh("session")
  let held = open_in(turns, messages, c, one)
  let #(b, second, two) = open(turns, messages)
  assert next(turns) == Ok(sessions.Claimed(second, b, "task", 1, two))
  assert next(turns) == Ok(sessions.NothingToClaim)
  assert sessions.sandbox_operations.finish(db, operation) == Ok(True)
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
  assert sessions.claim_turn(turns, key, 60, False)
    == Error(sessions.ClaimFinished)
}

pub fn a_claim_without_a_sandbox_is_not_replayed_with_one_test() -> Nil {
  use turns, messages, _ <- support.with_turns
  support.drain(turns, 1)
  let #(a, first, _) = open(turns, messages)
  let key = support.fresh("claim")
  assert sessions.claim_turn(turns, key, 60, False)
    == Ok(sessions.Claimed(first, a, "task", 1, ""))
  assert claim(turns, key) == Error(sessions.ClaimFinished)
}

pub fn a_turn_taken_over_keeps_its_name_test() -> Nil {
  use turns, messages, db <- support.with_turns
  support.drain(turns, 1)
  let #(a, first, one) = open(turns, messages)
  assert next(turns) == Ok(sessions.Claimed(first, a, "task", 1, one))
  let assert Ok(_) = forced.expire_lease(db, first)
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
  use turns, messages, db <- support.with_turns
  support.drain(turns, 1)
  let #(a, first, one) = open(turns, messages)
  assert next(turns) == Ok(sessions.Claimed(first, a, "task", 1, one))
  let assert Ok(_) = forced.rename_session(db, a, support.fresh("sandbox"))
  let assert Ok(_) = forced.expire_lease(db, first)
  assert next(turns) == Ok(sessions.Claimed(first, a, "task", 2, one))
}

/// An engine from before the sandbox names could only have held the local one.
pub fn a_claim_without_a_name_holds_the_local_sandbox_test() -> Nil {
  use turns, messages, db <- support.with_turns
  support.drain(turns, 1)
  let old = support.fresh("session")
  let first = open_in(turns, messages, old, "local")
  assert next(turns) == Ok(sessions.Claimed(first, old, "task", 1, "local"))
  let assert Ok(_) = forced.forget_sandbox(db, first)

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
