import gleam/list
import gleam/option.{None, Some}
import gleam/string
import task_assignments
import task_erasure
import task_personal
import tasks
import tasks/database

pub fn erasing_a_chat_or_its_owner_removes_pending_updates_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("person/owner")
  let store = tasks.postgres(db)
  let first = database.task(store, board, [])
  let other = database.task(store, board, [])
  let pending = fn() {
    let assert Ok(all) = task_personal.pending(db)
    list.filter_map(all, fn(notice) {
      case notice.board_id == board {
        True -> Ok(notice.task_id)
        False -> Error(Nil)
      }
    })
  }
  list.each([first, other], fn(task) {
    assert task_personal.origin(db, board, task, task, "turn") == Ok(Nil)
    assert task_personal.origin(db, board, task, "foreign", "turn")
      == Error(tasks.NotAllowed)
    assert tasks.cancel(store, board, task) == Ok(tasks.Applied)
  })
  assert pending() == [first, other]
  assert task_erasure.evidence(db, [first], []) == Ok(Nil)
  assert pending() == [other]
  assert task_erasure.board(db, board) == Ok(Nil)
  assert pending() == []
}

pub fn a_late_failure_cannot_release_a_new_attempt_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("person/owner")
  let store = tasks.postgres(db)
  let task = database.task(store, board, [])
  let assert Ok(_) =
    database.assign(
      store,
      board,
      task,
      0,
      Some("agent"),
      task_assignments.needs_review,
    )
  let claim = fn() {
    let assert Ok(_) =
      tasks.claim(
        store,
        board,
        task,
        "agent/owner",
        database.fresh("claim"),
        60,
        Some("agent"),
      )
    Nil
  }
  claim()
  // The hub may be offline for longer than the opening lease.
  database.expire(db, task)
  let fail = fn(revision, kind) {
    let notice = Some(tasks.ConversationNotOpened)
    task_personal.failed(db, board, task, revision, kind, "lost", notice)
  }
  assert fail(1, task_personal.OpeningFailed) == Ok(Nil)
  // A release keeps the code of the failure in the history of the attempt.
  let assert Ok([attempt]) = task_assignments.attempts(store, board, task)
  let code = case string.starts_with(board, "person/") {
    True -> Some("conversation_not_opened")
    False -> None
  }
  assert attempt.note_code == code
  claim()
  assert fail(1, task_personal.OpeningFailed) == Error(tasks.StaleClaim)
  assert fail(2, task_personal.TurnFailed("other", "turn"))
    == Error(tasks.StaleClaim)
  assert database.status(store, board, task) == tasks.Running
}
