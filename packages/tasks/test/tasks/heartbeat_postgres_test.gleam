import gleam/option
import tasks
import tasks/db

pub fn a_heartbeat_moves_the_end_of_the_lease_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres(db)
  let board = db.fresh("board")
  let id = db.task(store, board, [])
  let key = db.fresh("key")
  let assert Ok(tasks.Lease(claim_no:, ..)) = db.claim(store, board, id, key)
  let beat = fn() {
    tasks.heartbeat(
      store,
      board_id: board,
      task_id: id,
      claim_no:,
      ttl_seconds: 600,
    )
  }
  assert beat() == Ok(tasks.Lease(claim_no, 600))
  assert beat() == Ok(tasks.Lease(claim_no, 600))
  let assert Ok(tasks.Lease(seconds:, ..)) = db.claim(store, board, id, key)
  assert seconds > 590
}

pub fn a_lease_that_ends_while_a_call_waits_is_refused_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres(db)
  let board = db.fresh("board")
  let short = fn() {
    let id = db.task(store, board, [])
    let assert Ok(lease) =
      tasks.claim(
        store,
        board_id: board,
        task_id: id,
        worker_id: "worker-1",
        claim_key: db.fresh("key"),
        ttl_seconds: 1,
        assignee: option.None,
      )
    #(id, lease.claim_no)
  }
  let #(id, claim_no) = short()
  assert db.while_held(db, id, fn() { db.finish(store, board, id, claim_no) })
    == Error(tasks.StaleClaim)
  let #(id, claim_no) = short()
  assert db.while_held(db, id, fn() {
      tasks.heartbeat(
        store,
        board_id: board,
        task_id: id,
        claim_no:,
        ttl_seconds: 60,
      )
    })
    == Error(tasks.StaleClaim)
}
