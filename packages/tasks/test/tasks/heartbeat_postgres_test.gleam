import gleam/option
import tasks
import tasks/database

pub fn a_heartbeat_moves_the_end_of_the_lease_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let id = database.task(store, board, [])
  let key = database.fresh("key")
  let assert Ok(tasks.Lease(claim_no:, ..)) =
    database.claim(store, board, id, key)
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
  // More than half is left now, so nothing is written.
  let assert Ok(tasks.Lease(seconds: left, ..)) = beat()
  assert left > 590 && left < 600
  let cut =
    tasks.heartbeat(
      store,
      board_id: board,
      task_id: id,
      claim_no:,
      ttl_seconds: 300,
    )
  assert cut == Ok(tasks.Lease(claim_no, 300))
  let assert Ok(tasks.Lease(seconds:, ..)) =
    database.claim(store, board, id, key)
  assert seconds > 290 && seconds <= 300
}

pub fn a_lease_that_ends_while_a_call_waits_is_refused_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let short = fn() {
    let id = database.task(store, board, [])
    let assert Ok(lease) =
      tasks.claim(
        store,
        board_id: board,
        task_id: id,
        worker_id: "worker-1",
        claim_key: database.fresh("key"),
        ttl_seconds: 1,
        assignee: option.None,
      )
    #(id, lease.claim_no)
  }
  let #(id, claim_no) = short()
  assert database.while_held(database, id, fn() {
      database.finish(store, board, id, claim_no)
    })
    == Error(tasks.StaleClaim)
  let #(id, claim_no) = short()
  assert database.while_held(database, id, fn() {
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
