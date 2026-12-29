import tasks
import tasks/database

pub fn a_cancel_stops_the_running_worker_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let id = database.task(store, board, [])
  let key = database.fresh("key")
  let assert Ok(tasks.Lease(claim_no:, ..)) =
    database.claim(store, board, id, key)
  let cancel = fn() { tasks.cancel(store, board_id: board, task_id: id) }
  assert cancel() == Ok(tasks.Applied)
  assert cancel() == Ok(tasks.Repeated)
  assert database.finish(store, board, id, claim_no) == Error(tasks.StaleClaim)
  assert tasks.release(store, board_id: board, task_id: id, claim_no:)
    == Error(tasks.StaleClaim)
  assert database.claim(store, board, id, key) == Error(tasks.StaleClaim)
  assert database.claim(store, board, id, database.fresh("key"))
    == Error(tasks.NotAllowed)
  assert database.status(store, board, id) == tasks.Cancelled
}

pub fn done_is_final_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let id = database.task(store, board, [])
  database.complete(store, board, id)
  assert tasks.cancel(store, board_id: board, task_id: id)
    == Error(tasks.NotAllowed)
}
