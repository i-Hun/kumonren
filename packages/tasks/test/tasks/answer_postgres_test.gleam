import tasks
import tasks/db.{fresh, status, task, with_db}

pub fn an_accept_frees_the_children_and_repeats_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  let id = db.reviewed(store, board)
  let child = task(store, board, [id])
  let claim_no = db.start(store, board, id)
  let assert Ok(tasks.Applied) = db.finish(store, board, id, claim_no)
  let accept = fn(claim_no) {
    tasks.accept(store, board_id: board, task_id: id, claim_no:)
  }
  assert accept(claim_no - 1) == Error(tasks.StaleClaim)
  assert accept(claim_no) == Ok(tasks.Applied)
  assert accept(claim_no) == Ok(tasks.Repeated)
  assert tasks.send_back(store, board_id: board, task_id: id, claim_no:)
    == Error(tasks.NotAllowed)
  assert status(store, board, id) == tasks.Done
  assert status(store, board, child) == tasks.Ready
}

pub fn a_delayed_answer_never_acts_on_a_newer_attempt_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  let id = db.reviewed(store, board)
  let first = db.start(store, board, id)
  let assert Ok(tasks.Applied) = db.finish(store, board, id, first)
  let back = fn(claim_no) {
    tasks.send_back(store, board_id: board, task_id: id, claim_no:)
  }
  assert back(first) == Ok(tasks.Applied)
  assert back(first) == Ok(tasks.Repeated)
  assert status(store, board, id) == tasks.Ready
  let second = db.start(store, board, id)
  let assert Ok(tasks.Applied) = db.finish(store, board, id, second)
  assert back(first) == Error(tasks.StaleClaim)
  assert status(store, board, id) == tasks.Review
}

pub fn an_unblock_needs_a_blocked_attempt_and_repeats_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  let id = task(store, board, [])
  let unblock = fn(claim_no) {
    tasks.unblock(store, board_id: board, task_id: id, claim_no:)
  }
  assert unblock(0) == Error(tasks.NotAllowed)
  let claim_no = db.start(store, board, id)
  assert unblock(claim_no) == Error(tasks.NotAllowed)
  let assert Ok(tasks.Applied) =
    tasks.block(
      store,
      board_id: board,
      task_id: id,
      claim_no:,
      reason: tasks.NeedsInput,
      note: "which one?",
    )
  assert unblock(claim_no) == Ok(tasks.Applied)
  assert unblock(claim_no) == Ok(tasks.Repeated)
  assert status(store, board, id) == tasks.Ready
}
