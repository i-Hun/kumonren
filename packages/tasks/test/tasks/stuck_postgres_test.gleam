import gleam/list
import gleam/option.{None, Some}
import task_erasure
import task_history
import task_personal
import task_stuck
import tasks
import tasks/database

pub fn what_was_handed_and_decided_is_kept_until_erasure_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("person/owner")
  let store = tasks.postgres(db)
  let task = database.task(store, board, [])
  assert task_stuck.origin_of(db, board, task) == Ok(None)
  let assert Ok(Nil) = task_personal.origin(db, board, task, task, "turn")
  assert task_stuck.origin_of(db, board, task) == Ok(Some(task))

  let handed = fn(claim_no, reason) {
    task_stuck.handed(db, task, claim_no, "", reason)
  }
  assert handed(1, "first") == Ok(task_stuck.Handed(False, False))
  assert task_stuck.hand_over(db, task, 1, "", "first") == Ok(Nil)
  assert task_stuck.hand_over(db, task, 1, "", "first") == Ok(Nil)
  assert handed(1, "first") == Ok(task_stuck.Handed(True, True))
  assert handed(2, "first") == Ok(task_stuck.Handed(False, True))
  assert handed(2, "second") == Ok(task_stuck.Handed(False, False))

  let decide = fn() { task_stuck.decided(db, board, task, "restart", "call-1") }
  assert decide() == Ok(Nil)
  assert task_stuck.tried(db, task)
    == Ok([task_stuck.Decision("restart", "call-1")])
  let assert Ok(history) = task_history.read(db, board, task, [])
  let assert Ok(entry) = list.last(history)
  assert #(entry.change, entry.who, entry.detail)
    == #("agent_decision", "agent", Some("restart"))

  assert task_erasure.blank(db, [task]) == Ok(Nil)
  assert handed(1, "first") == Ok(task_stuck.Handed(False, False))
  assert task_stuck.tried(db, task) == Ok([])

  // Erasing the conversation takes the rows with the address of the card.
  assert task_stuck.hand_over(db, task, 1, "", "first") == Ok(Nil)
  assert task_erasure.evidence(db, [task], []) == Ok(Nil)
  assert handed(1, "first") == Ok(task_stuck.Handed(False, False))
}
