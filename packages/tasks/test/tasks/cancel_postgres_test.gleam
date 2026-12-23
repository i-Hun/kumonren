import tasks
import tasks/db.{fresh, status, task, with_db}

pub fn a_cancel_stops_the_running_worker_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  let id = task(store, board, [])
  let key = fresh("key")
  let assert Ok(tasks.Lease(claim_no:, ..)) = db.claim(store, board, id, key)
  let cancel = fn() { tasks.cancel(store, board_id: board, task_id: id) }
  assert cancel() == Ok(tasks.Applied)
  assert cancel() == Ok(tasks.Repeated)
  assert db.finish(store, board, id, claim_no) == Error(tasks.StaleClaim)
  assert tasks.release(store, board_id: board, task_id: id, claim_no:)
    == Error(tasks.StaleClaim)
  assert db.claim(store, board, id, key) == Error(tasks.StaleClaim)
  assert db.claim(store, board, id, fresh("key")) == Error(tasks.NotAllowed)
  assert status(store, board, id) == tasks.Cancelled
}

pub fn done_is_final_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  let id = task(store, board, [])
  db.complete(store, board, id)
  assert tasks.cancel(store, board_id: board, task_id: id)
    == Error(tasks.NotAllowed)
}
