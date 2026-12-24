import gleam/list
import gleam/option
import gleam/result
import pog
import tasks
import tasks/db.{at_once, claim, expire, fresh, status, task, with_db}
import tasks/sql

pub fn of_claims_at_once_exactly_one_succeeds_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  use _ <- list.each(list.repeat(Nil, 10))
  let id = task(store, board, [])
  let answers =
    at_once([
      fn() { claim(store, board, id, fresh("key")) },
      fn() { claim(store, board, id, fresh("key")) },
    ])
  assert list.count(answers, result.is_ok) == 1
  assert list.count(answers, fn(answer) { answer == Error(tasks.NotAllowed) })
    == 1
}

pub fn a_repeated_claim_gets_the_same_lease_while_it_lives_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  let id = task(store, board, [])
  let key = fresh("key")
  assert claim(store, board, id, key) == Ok(tasks.Lease(1, 60))
  let assert Ok(tasks.Lease(claim_no: 1, seconds:)) =
    claim(store, board, id, key)
  assert seconds > 50 && seconds <= 60
  expire(db, id)
  assert claim(store, board, id, key) == Error(tasks.StaleClaim)
  assert claim(store, board, id, fresh("key")) == Ok(tasks.Lease(2, 60))
  assert claim(store, board, id, key) == Error(tasks.StaleClaim)
}

pub fn a_claim_key_belongs_to_one_task_and_worker_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  let id = task(store, board, [])
  let other = task(store, board, [])
  let key = fresh("key")
  let assert Ok(_) = claim(store, board, id, key)
  assert claim(store, board, other, key) == Error(tasks.ClaimKeyReused)
  assert tasks.claim(
      store,
      board_id: board,
      task_id: id,
      worker_id: "worker-2",
      claim_key: key,
      ttl_seconds: 60,
      assignee: option.None,
    )
    == Error(tasks.ClaimKeyReused)
  assert status(store, board, other) == tasks.Ready
}

pub fn one_key_for_two_tasks_at_once_claims_one_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  use _ <- list.each(list.repeat(Nil, 10))
  let first = task(store, board, [])
  let second = task(store, board, [])
  let key = fresh("key")
  let answers =
    at_once([
      fn() { claim(store, board, first, key) },
      fn() { claim(store, board, second, key) },
    ])
  assert list.count(answers, result.is_ok) == 1
  assert list.count(answers, fn(answer) {
      answer == Error(tasks.ClaimKeyReused)
    })
    == 1
}

pub fn a_dead_worker_is_replaced_and_then_refused_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  let id = task(store, board, [])
  let old = db.start(store, board, id)
  expire(db, id)
  let calls = fn() {
    let finish = db.finish(store, board, id, old)
    let block =
      tasks.block(
        store,
        board_id: board,
        task_id: id,
        claim_no: old,
        reason: tasks.Transient,
        note: "late",
      )
    let release =
      tasks.release(store, board_id: board, task_id: id, claim_no: old)
    let heartbeat =
      tasks.heartbeat(
        store,
        board_id: board,
        task_id: id,
        claim_no: old,
        ttl_seconds: 60,
      )
      |> result.replace(tasks.Applied)
    [finish, block, release, heartbeat]
  }
  let stale = list.repeat(Error(tasks.StaleClaim), 4)
  // Refused already before anybody else claims.
  assert calls() == stale
  assert db.start(store, board, id) == old + 1
  assert calls() == stale
  assert status(store, board, id) == tasks.Running
}

pub fn a_task_that_waits_cannot_be_claimed_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  let parent = task(store, board, [])
  let child = task(store, board, [parent])
  assert claim(store, board, child, fresh("key")) == Error(tasks.NotAllowed)
}

/// The clock is read twice, so a lease may end between the check and the count.
pub fn the_seconds_left_are_never_negative_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  let id = task(store, board, [])
  let _ = db.start(store, board, id)
  expire(db, id)
  let assert Ok(pog.Returned(rows: [row], ..)) = sql.read_task(db, board, id)
  assert row.seconds_left == 0
}
