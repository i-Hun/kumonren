import gleam/list
import gleam/option.{None, Some}
import tasks
import tasks/db.{at_once, fresh, status, task, with_db}

pub fn a_repeated_finish_is_repeated_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  let id = task(store, board, [])
  let claim_no = db.start(store, board, id)
  assert db.finish(store, board, id, claim_no + 1) == Error(tasks.StaleClaim)
  assert db.finish(store, board, id, claim_no) == Ok(tasks.Applied)
  assert db.finish(store, board, id, claim_no) == Ok(tasks.Repeated)
  assert tasks.release(store, board_id: board, task_id: id, claim_no:)
    == Error(tasks.StaleClaim)
  assert status(store, board, id) == tasks.Done
}

pub fn a_reviewed_task_cannot_skip_review_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  let id = db.reviewed(store, board)
  let child = task(store, board, [id])
  let claim_no = db.start(store, board, id)
  assert db.finish(store, board, id, claim_no) == Ok(tasks.Applied)
  assert db.finish(store, board, id, claim_no) == Ok(tasks.Repeated)
  assert status(store, board, id) == tasks.Review
  assert status(store, board, child) == tasks.Todo
}

pub fn a_block_keeps_its_reason_and_note_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  let id = task(store, board, [])
  let claim_no = db.start(store, board, id)
  let block = fn(reason, note) {
    tasks.block(store, board_id: board, task_id: id, claim_no:, reason:, note:)
  }
  assert block(tasks.NoAccess, "no key") == Ok(tasks.Applied)
  assert db.get(store, board, id).block
    == Some(tasks.Block(tasks.NoAccess, "no key"))
  assert block(tasks.NoAccess, "no key") == Ok(tasks.Repeated)
  assert block(tasks.NeedsInput, "no key") == Error(tasks.StaleClaim)
  assert block(tasks.NoAccess, "other") == Error(tasks.StaleClaim)
  assert db.finish(store, board, id, claim_no) == Error(tasks.StaleClaim)
  // A delayed repeat stays a repeat after the owner moved on.
  assert tasks.unblock(store, board_id: board, task_id: id, claim_no:)
    == Ok(tasks.Applied)
  assert db.get(store, board, id).block == None
  assert block(tasks.NoAccess, "no key") == Ok(tasks.Repeated)
  assert status(store, board, id) == tasks.Ready
}

pub fn a_repeated_release_does_not_touch_the_next_attempt_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  let id = task(store, board, [])
  let claim_no = db.start(store, board, id)
  let release = fn() {
    tasks.release(store, board_id: board, task_id: id, claim_no:)
  }
  assert release() == Ok(tasks.Applied)
  assert release() == Ok(tasks.Repeated)
  assert status(store, board, id) == tasks.Ready
  assert db.start(store, board, id) == claim_no + 1
  assert release() == Ok(tasks.Repeated)
  assert status(store, board, id) == tasks.Running
}

pub fn two_parents_finishing_at_once_free_their_children_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  use _ <- list.each(list.repeat(Nil, 15))
  let first = task(store, board, [])
  let second = task(store, board, [])
  let children = [
    task(store, board, [first, second]),
    task(store, board, [second, first]),
    task(store, board, [first, second]),
  ]
  let first_no = db.start(store, board, first)
  let second_no = db.start(store, board, second)
  assert at_once([
      fn() { db.finish(store, board, first, first_no) },
      fn() { db.finish(store, board, second, second_no) },
    ])
    == [Ok(tasks.Applied), Ok(tasks.Applied)]
  assert list.map(children, status(store, board, _))
    == [tasks.Ready, tasks.Ready, tasks.Ready]
}
