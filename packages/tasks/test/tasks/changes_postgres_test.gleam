import gleam/list
import gleam/option
import pog
import task_changes
import task_erasure
import tasks
import tasks/database

fn claimed(db: pog.Connection, board: String) -> String {
  let store = tasks.postgres(db)
  let task = database.task(store, board, [])
  let assert Ok(_) =
    tasks.claim(
      store,
      board_id: board,
      task_id: task,
      worker_id: "session/original",
      claim_key: database.fresh("key"),
      ttl_seconds: 60,
      assignee: option.None,
    )
  task
}

pub fn competing_pins_bind_exactly_one_operation_to_the_task_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("board")
  let task = claimed(db, board)
  assert task_changes.current(db, board) == Error(task_changes.Conflict)
  let first = "one\n"
  let other = "one"
  let results =
    database.at_once([
      fn() { task_changes.pin(db, board, task, first) },
      fn() { task_changes.pin(db, board, task, other) },
      fn() { task_changes.pin(db, board, task, first) },
    ])
  let assert Ok(saved) = task_changes.current(db, board)
  let conflict = Error(task_changes.Conflict)
  assert saved
    == task_changes.Binding(
      task,
      saved.operation,
      0,
      "",
      "session/original",
      option.None,
      option.None,
    )
  assert {
      saved.operation == first && results == [Ok(saved), conflict, Ok(saved)]
    }
    || {
      saved.operation == other && results == [conflict, Ok(saved), conflict]
    }
}

pub fn one_writer_can_advance_a_version_even_on_identical_retries_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("board")
  let task = claimed(db, board)
  let operation = "opaque"
  let assert Ok(pin) = task_changes.pin(db, board, task, operation)
  let write = fn(state: String) {
    fn() { task_changes.save(db, board, task, pin.version, state) }
  }
  let results = database.at_once([write("A"), write("A"), write("B")])
  let assert Ok(saved) = task_changes.current(db, board)
  assert saved.state == "A" || saved.state == "B"
  assert saved == task_changes.Binding(..pin, state: saved.state, version: 1)
  assert list.count(results, fn(value) { value == Ok(saved) }) == 1
  assert list.count(results, fn(value) { value == Error(task_changes.Conflict) })
    == 2
  assert task_changes.pin(db, board, task, operation) == Ok(saved)
  assert task_changes.pin(db, board, task, "other")
    == Error(task_changes.Conflict)
  assert task_changes.save(db, board, task, pin.version, "stale")
    == Error(task_changes.Conflict)
  assert task_changes.current(db, board) == Ok(saved)
}

pub fn a_reclaim_preserves_uncertain_state_but_fences_the_old_writer_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("board")
  let task = claimed(db, board)
  let assert Ok(pin) = task_changes.pin(db, board, task, "original")
  let assert Ok(old) =
    task_changes.save(db, board, task, pin.version, "uncertain")
  database.expire(db, task)
  let conflict = Error(task_changes.Conflict)
  assert task_changes.current(db, board) == conflict
  assert task_changes.pin(db, board, task, "original") == conflict
  assert task_changes.save(db, board, task, old.version, "expired") == conflict
  let store = tasks.postgres(db)
  let key = database.fresh("claim")
  let assert Ok(_) = database.claim(store, board, task, key)
  assert task_changes.save(db, board, task, old.version, "late") == conflict
  let assert Ok(next) = task_changes.current(db, board)
  assert next
    == task_changes.Binding(..old, worker: "worker-1", version: old.version + 1)
  let assert Ok(_) = database.claim(store, board, task, key)
  assert task_changes.pin(db, board, task, "other") == conflict
  assert task_changes.pin(db, board, task, "original") == Ok(next)
  let assert Ok(updated) =
    task_changes.save(db, board, task, next.version, "resolved")
  assert updated.state == "resolved"
}

pub fn another_claim_by_the_same_worker_still_fences_the_attempt_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("board")
  let store = tasks.postgres(db)
  let task = database.task(store, board, [])
  let attempt = database.start(store, board, task)
  let assert Ok(old) = task_changes.pin(db, board, task, "original")
  let assert Ok(_) =
    tasks.release(store, board_id: board, task_id: task, claim_no: attempt)
  assert database.start(store, board, task) == attempt + 1
  assert task_changes.save(db, board, task, old.version, "late")
    == Error(task_changes.Conflict)
  assert task_changes.current(db, board)
    == Ok(task_changes.Binding(..old, version: old.version + 1))
}

pub fn a_pin_is_scoped_to_the_board_and_a_live_card_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("board")
  let other = database.fresh("other")
  let store = tasks.postgres(db)
  let task = database.task(store, board, [])
  let conflict = Error(task_changes.Conflict)
  assert task_changes.pin(db, board, task, "early") == conflict
  let attempt = database.start(store, board, task)
  assert task_changes.pin(db, other, task, "elsewhere") == conflict
  let assert Ok(pin) = task_changes.pin(db, board, task, "real")
  assert task_changes.current(db, other) == conflict
  assert task_changes.save(db, other, task, pin.version, "foreign") == conflict
  assert task_changes.current(db, board) == Ok(pin)
  let assert Ok(_) = database.finish(store, board, task, attempt)
  assert task_changes.current(db, board) == conflict
  assert task_changes.pin(db, board, task, "real") == conflict
  assert task_changes.save(db, board, task, pin.version, "closed") == conflict
}

pub fn a_save_rechecks_the_lease_after_waiting_for_the_task_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("board")
  let task = claimed(db, board)
  let assert Ok(pin) = task_changes.pin(db, board, task, "original")
  let assert Ok(_) =
    tasks.heartbeat(
      tasks.postgres(db),
      board_id: board,
      task_id: task,
      claim_no: 1,
      ttl_seconds: 1,
    )
  assert database.while_held(db, task, fn() {
      task_changes.save(db, board, task, pin.version, "late")
    })
    == Error(task_changes.Conflict)
}

pub fn a_second_live_pin_stops_reads_and_writes_until_it_expires_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("board")
  let task = claimed(db, board)
  let assert Ok(first) = task_changes.pin(db, board, task, "first")
  let other = claimed(db, board)
  assert task_changes.current(db, board) == Ok(first)
  let assert Ok(second) = task_changes.pin(db, board, other, "second")
  let conflict = Error(task_changes.Conflict)
  assert task_changes.current(db, board) == conflict
  assert task_changes.save(db, board, task, first.version, "ambiguous")
    == conflict
  database.expire(db, other)
  assert task_changes.save(db, board, other, second.version, "wrong task")
    == conflict
  assert task_changes.current(db, board) == Ok(first)
}

pub fn erasure_prevents_a_late_save_or_repin_even_after_reclaim_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("board")
  let task = claimed(db, board)
  let unpinned = claimed(db, board)
  let assert Ok(pin) = task_changes.pin(db, board, task, "sensitive")
  let assert Ok(saved) =
    task_changes.save(db, board, task, pin.version, "private")
  let assert Ok(Nil) = task_erasure.blank(db, [task, unpinned])
  let conflict = Error(task_changes.Conflict)
  assert task_changes.current(db, board) == conflict
  assert task_changes.save(db, board, task, saved.version, "late") == conflict
  assert task_changes.pin(db, board, unpinned, "late") == conflict
  database.expire(db, task)
  let _ = database.start(tasks.postgres(db), board, task)
  assert task_changes.pin(db, board, task, "sensitive") == conflict
  assert task_changes.pin(db, board, task, "replacement") == conflict
}

pub fn a_card_with_the_owners_answer_can_still_be_blanked_test() -> Nil {
  use db <- database.with_db
  let store = tasks.postgres(db)
  let board = database.fresh("board")
  let task = claimed(db, board)
  let assert Ok(_) =
    tasks.block(
      store,
      board_id: board,
      task_id: task,
      claim_no: 1,
      reason: tasks.NeedsInput,
      note: "private",
    )
  let assert Ok(_) =
    tasks.unblock(store, board_id: board, task_id: task, claim_no: 1)
  assert task_erasure.blank(db, [task]) == Ok(Nil)
}
