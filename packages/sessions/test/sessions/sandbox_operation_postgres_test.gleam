//// A paused engine and a paused launcher have different rights. Move the
//// lease deadline, not the wall clock, to expose both orderings of admission.

import gleam/bit_array
import gleam/crypto
import gleam/erlang/process
import gleam/list
import gleam/option.{Some}
import gleam/string
import pog
import sessions
import sessions/claim_turn/sql as claims
import sessions/forced_end/sql as forced
import sessions/lock_holder/sql as locks
import sessions/sandbox_operation/sql as operations
import sessions/store
import sessions/support
import storage

type Lease {
  Lease(
    database: pog.Connection,
    turns: sessions.TurnStore,
    name: String,
    session_id: String,
    turn: String,
    number: Int,
  )
}

fn operation() -> String {
  crypto.strong_random_bytes(16) |> bit_array.base16_encode
}

fn open(
  turns: sessions.TurnStore,
  messages: sessions.MessageStore,
  name: String,
) -> #(String, String) {
  let id = support.fresh("session")
  let sequence = support.message_in(messages, id, name, "task")
  #(id, support.open_turn(turns, id, sequence))
}

fn claim(
  turns: sessions.TurnStore,
) -> Result(sessions.Claim, sessions.Refusal) {
  sessions.claim_turn(
    turns,
    support.fresh("engine"),
    60,
    sessions.with_sandboxes,
  )
}

fn personal(run: fn(Lease, sessions.MessageStore) -> Nil) -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let name = support.fresh("sandbox")
  let #(id, turn) = open(turns, messages, name)
  assert claim(turns) == Ok(sessions.Claimed(turn, id, "task", 1, name))
  run(Lease(database, turns, name, id, turn, 1), messages)
}

fn admit(
  lease: Lease,
  action: String,
  id: String,
) -> Result(sessions.OperationChange, storage.Failure) {
  sessions.sandbox_operations.admit(
    lease.database,
    id,
    lease.name,
    action,
    lease.turn,
    lease.session_id,
    lease.number,
    fn(_, _) { Ok(Nil) },
  )
}

fn withdraw(
  lease: Lease,
  action: String,
  id: String,
) -> Result(sessions.Withdrawal, storage.Failure) {
  sessions.sandbox_operations.withdraw(
    lease.database,
    id,
    lease.name,
    action,
    lease.turn,
    lease.session_id,
    lease.number,
    fn(_, _) { Ok(Nil) },
  )
}

fn ask_stop(lease: Lease) -> Nil {
  assert sessions.stop_turn(lease.turns, lease.session_id, lease.turn)
    == Ok(sessions.StopAsked)
  // The engine has already been told to interrupt, before it is suspended.
  assert sessions.renew_claim(lease.turns, lease.turn, lease.number, 60)
    == Error(sessions.TurnStopped)
}

fn expire(lease: Lease) -> Nil {
  let assert Ok(changed) = forced.expire_lease(lease.database, lease.turn)
  assert changed.count == 1
}

fn reap(lease: Lease) -> Nil {
  support.close_all(lease.turns)
  assert support.state(lease.turns, lease.session_id) == sessions.Stopped
}

pub fn a_stop_delayed_until_after_reaping_cannot_interrupt_the_successor_test() -> Nil {
  use old, messages <- personal
  ask_stop(old)
  expire(old)
  reap(old)
  let #(id, next) = open(old.turns, messages, old.name)
  assert claim(old.turns) == Ok(sessions.Claimed(next, id, "task", 1, old.name))
  assert admit(old, "stop", operation()) == Ok(sessions.operation_unchanged)
  assert admit(old, "state", operation()) == Ok(sessions.operation_unchanged)
  let current = Lease(..old, turn: next, session_id: id)
  let command = operation()
  assert admit(current, "command", command) == Ok(sessions.operation_changed)
  assert admit(old, "stop", operation()) == Ok(sessions.operation_unchanged)
  assert sessions.sandbox_operations.finish(old.database, command)
    == Ok(sessions.operation_changed)
}

pub fn a_stop_admitted_before_the_pause_survives_reaping_test() -> Nil {
  use old, messages <- personal
  let #(id, next) = open(old.turns, messages, old.name)
  let stop = operation()
  assert admit(old, "stop", stop) == Ok(sessions.operation_unchanged)
  ask_stop(old)
  assert admit(old, "stop", stop) == Ok(sessions.operation_changed)
  assert admit(old, "command", operation()) == Ok(sessions.operation_unchanged)
  assert admit(old, "start", operation()) == Ok(sessions.operation_unchanged)
  expire(old)
  assert admit(old, "stop", operation()) == Ok(sessions.operation_unchanged)
  reap(old)
  assert claim(old.turns) == Ok(sessions.NothingToClaim)
  assert sessions.sandbox_operations.finish(old.database, operation())
    == Ok(sessions.operation_unchanged)
  assert claim(old.turns) == Ok(sessions.NothingToClaim)
  assert sessions.sandbox_operations.finish(old.database, stop)
    == Ok(sessions.operation_changed)
  assert claim(old.turns) == Ok(sessions.Claimed(next, id, "task", 1, old.name))
}

fn parallel_commands(lease: Lease) -> #(String, String) {
  let a = operation()
  let b = operation()
  let requests =
    list.map([a, b, a], fn(id) { fn() { #(id, admit(lease, "command", id)) } })
  let results = support.at_once(requests)
  assert list.contains(results, #(a, Ok(sessions.operation_changed)))
  assert list.contains(results, #(a, Ok(sessions.operation_unchanged)))
  assert list.contains(results, #(b, Ok(sessions.operation_changed)))
  #(a, b)
}

fn resume(old: Lease) -> Lease {
  expire(old)
  assert claim(old.turns)
    == Ok(sessions.Claimed(old.turn, old.session_id, "task", 2, old.name))
  Lease(..old, number: 2)
}

fn wait_for_both(
  old: Lease,
  messages: sessions.MessageStore,
  a: String,
  b: String,
) -> Nil {
  let #(id, next) = open(old.turns, messages, old.name)
  let key = support.fresh("next")
  let try_claim = fn() {
    sessions.claim_turn(old.turns, key, 60, sessions.with_sandboxes)
  }
  assert try_claim() == Ok(sessions.NothingToClaim)
  assert sessions.sandbox_operations.finish(old.database, a)
    == Ok(sessions.operation_changed)
  assert sessions.sandbox_operations.finish(old.database, a)
    == Ok(sessions.operation_unchanged)
  assert try_claim() == Ok(sessions.NothingToClaim)
  assert sessions.sandbox_operations.finish(old.database, b)
    == Ok(sessions.operation_changed)
  assert try_claim() == Ok(sessions.Claimed(next, id, "task", 1, old.name))
}

pub fn failure_after_takeover_does_not_free_orphan_commands_test() -> Nil {
  use old, messages <- personal
  let #(a, b) = parallel_commands(old)
  let current = resume(old)
  assert sessions.fail_turn(old.turns, old.turn, current.number, "failed")
    == Ok(sessions.TurnFailed)
  assert admit(current, "state", operation())
    == Ok(sessions.operation_unchanged)
  let name = support.fresh("independent")
  let #(id, other) = open(old.turns, messages, name)
  assert claim(old.turns) == Ok(sessions.Claimed(other, id, "task", 1, name))
  wait_for_both(old, messages, a, b)
}

pub fn silent_stop_does_not_free_orphan_commands_even_if_interruption_finished_test() -> Nil {
  use old, messages <- personal
  let #(a, b) = parallel_commands(old)
  let current = resume(old)
  ask_stop(current)
  assert admit(old, "stop", operation()) == Ok(sessions.operation_unchanged)
  list.each(["state", "stop"], fn(action) {
    let id = operation()
    assert admit(current, action, id) == Ok(sessions.operation_changed)
    assert sessions.sandbox_operations.finish(old.database, id)
      == Ok(sessions.operation_changed)
  })
  expire(current)
  reap(current)
  wait_for_both(old, messages, a, b)
}

pub fn new_generation_can_inspect_but_not_launch_until_old_work_finishes_test() -> Nil {
  use old, _ <- personal
  let #(a, b) = parallel_commands(old)
  let current = resume(old)
  list.each(["command", "start", "state", "stop"], fn(action) {
    assert admit(old, action, operation()) == Ok(sessions.operation_unchanged)
  })
  let state = operation()
  assert admit(current, "state", state) == Ok(sessions.operation_changed)
  assert sessions.sandbox_operations.finish(old.database, state)
    == Ok(sessions.operation_changed)
  assert sessions.sandbox_operations.finish(old.database, b)
    == Ok(sessions.operation_changed)
  list.each(["command", "start"], fn(action) {
    assert admit(current, action, operation())
      == Ok(sessions.operation_unchanged)
  })
  assert sessions.sandbox_operations.finish(old.database, a)
    == Ok(sessions.operation_changed)
  assert admit(current, "command", a) == Ok(sessions.operation_unchanged)
  list.each(["start", "command"], fn(action) {
    let id = operation()
    assert admit(current, action, id) == Ok(sessions.operation_changed)
    assert sessions.sandbox_operations.finish(old.database, id)
      == Ok(sessions.operation_changed)
  })
}

pub fn admission_rechecks_the_binding_and_lease_after_waiting_for_the_lock_test() -> Nil {
  use old, _ <- personal
  let command = operation()
  assert admit(Lease(..old, name: "other"), "command", command)
    == Ok(sessions.operation_unchanged)
  assert admit(Lease(..old, session_id: "other"), "command", command)
    == Ok(sessions.operation_unchanged)
  let reply = process.new_subject()
  let assert Ok(Nil) =
    storage.transaction(old.database, fn(_) { Nil }, fn(transaction) {
      let assert Ok(_) = locks.hold_turn(transaction, old.turn)
      process.spawn(fn() { process.send(reply, admit(old, "command", command)) })
      assert process.receive(reply, within: 100) == Error(Nil)
      let assert Ok(_) = forced.expire_lease(transaction, old.turn)
      Ok(Nil)
    })
  assert process.receive(reply, within: 5000)
    == Ok(Ok(sessions.operation_unchanged))
  assert sessions.sandbox_operations.finish(old.database, command)
    == Ok(sessions.operation_unchanged)
}

pub fn winning_the_running_index_rechecks_operations_hidden_from_the_candidate_snapshot_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let name = support.fresh("sandbox")
  let #(session, first) = open(turns, messages, name)
  let #(other, next) = open(turns, messages, name)
  let pending = string.lowercase(operation())
  let key = support.fresh("candidate")
  let candidate = fn() {
    sessions.claim_turn(turns, key, 60, sessions.with_sandboxes)
  }
  let reply = process.new_subject()
  let assert Ok(Nil) =
    storage.transaction(database, fn(_) { Nil }, fn(transaction) {
      // Hide the first turn's whole lifetime from the replica picking `next`.
      // It skips our locked parent, then waits on the unique sandbox index.
      let assert Ok(Some(_)) = store.locked_turn(transaction, first)
      let assert Ok(_) =
        claims.start_lease(
          transaction,
          first,
          support.fresh("owner"),
          1,
          60,
          name,
        )
      let assert Ok(saved) =
        operations.admit(
          transaction,
          pending,
          "command",
          first,
          session,
          1,
          name,
        )
      assert saved.count == 1
      process.spawn(fn() { process.send(reply, candidate()) })
      assert process.receive(reply, within: 100) == Error(Nil)
      let assert Ok(_) = forced.force_end(transaction, first, "failed")
      Ok(Nil)
    })
  assert process.receive(reply, within: 5000) == Ok(Ok(sessions.NothingToClaim))
  assert sessions.sandbox_operations.finish(database, pending)
    == Ok(sessions.operation_changed)
  assert candidate() == Ok(sessions.Claimed(next, other, "task", 1, name))
}

pub fn a_withdrawn_admission_blocks_nobody_test() -> Nil {
  use old, messages <- personal
  let #(id, next) = open(old.turns, messages, old.name)
  let command = operation()
  assert admit(old, "command", command) == Ok(sessions.operation_changed)
  // The launcher asks late: the turn has ended and another one waits.
  assert sessions.fail_turn(old.turns, old.turn, old.number, "failed")
    == Ok(sessions.TurnFailed)
  assert claim(old.turns) == Ok(sessions.NothingToClaim)
  assert withdraw(Lease(..old, name: "other"), "command", command)
    == Ok(sessions.withdrawal_refused)
  assert withdraw(old, "start", command) == Ok(sessions.withdrawal_refused)
  assert withdraw(old, "command", command) == Ok(sessions.withdrawn)
  assert withdraw(old, "command", command) == Ok(sessions.withdrawn)
  assert sessions.sandbox_operations.finish(old.database, command)
    == Ok(sessions.operation_unchanged)
  assert claim(old.turns) == Ok(sessions.Claimed(next, id, "task", 1, old.name))
}

pub fn an_admission_after_its_withdrawal_is_refused_test() -> Nil {
  use old, _ <- personal
  let command = operation()
  assert withdraw(old, "command", command) == Ok(sessions.withdrawn)
  assert admit(old, "command", command) == Ok(sessions.operation_unchanged)
  assert withdraw(old, "command", command) == Ok(sessions.withdrawn)
  assert sessions.sandbox_operations.finish(old.database, command)
    == Ok(sessions.operation_unchanged)
  // Only this operation is spent.
  let other = operation()
  assert admit(old, "command", other) == Ok(sessions.operation_changed)
  assert sessions.sandbox_operations.finish(old.database, other)
    == Ok(sessions.operation_changed)
}

pub fn a_withdrawal_for_no_operation_of_a_turn_is_refused_test() -> Nil {
  use old, _ <- personal
  assert withdraw(old, "command", "ab") == Ok(sessions.withdrawal_refused)
  assert withdraw(old, "remove", operation()) == Ok(sessions.withdrawal_refused)
  assert withdraw(Lease(..old, turn: "nobody"), "command", operation())
    == Ok(sessions.withdrawal_refused)
  assert withdraw(Lease(..old, session_id: "other"), "command", operation())
    == Ok(sessions.withdrawal_refused)
}

type Reply {
  Admission(Result(sessions.OperationChange, storage.Failure))
  Withdrawal(Result(sessions.Withdrawal, storage.Failure))
}

pub fn a_withdrawal_and_its_admission_at_once_leave_nothing_open_test() -> Nil {
  use old, _ <- personal
  use _ <- list.each(list.repeat(Nil, 20))
  let id = operation()
  let results =
    support.at_once([
      fn() { Admission(admit(old, "command", id)) },
      fn() { Withdrawal(withdraw(old, "command", id)) },
    ])
  assert list.contains(results, Withdrawal(Ok(sessions.withdrawn)))
  assert sessions.sandbox_operations.finish(old.database, id)
    == Ok(sessions.operation_unchanged)
}
