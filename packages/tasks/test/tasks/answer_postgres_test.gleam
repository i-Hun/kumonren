import gleam/list
import gleam/option
import tasks
import tasks/db

pub fn an_accept_frees_the_children_and_repeats_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres(db)
  let board = db.fresh("board")
  let id = db.reviewed(store, board)
  let child = db.task(store, board, [id])
  let claim_no = db.start(store, board, id)
  let assert Ok(tasks.Applied) = db.finish(store, board, id, claim_no)
  let accept = fn(claim_no) {
    tasks.accept(store, board_id: board, task_id: id, claim_no:)
  }
  assert accept(claim_no - 1) == Error(tasks.StaleClaim)
  assert accept(claim_no) == Ok(tasks.Applied)
  assert accept(claim_no) == Ok(tasks.Repeated)
  assert tasks.send_back(
      store,
      board_id: board,
      task_id: id,
      claim_no:,
      note: option.None,
    )
    == Error(tasks.NotAllowed)
  assert db.status(store, board, id) == tasks.Done
  assert db.status(store, board, child) == tasks.Ready
}

pub fn a_delayed_answer_never_acts_on_a_newer_attempt_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres(db)
  let board = db.fresh("board")
  let id = db.reviewed(store, board)
  let first = db.start(store, board, id)
  let assert Ok(tasks.Applied) = db.finish(store, board, id, first)
  let back = fn(claim_no) {
    tasks.send_back(
      store,
      board_id: board,
      task_id: id,
      claim_no:,
      note: option.None,
    )
  }
  assert back(first) == Ok(tasks.Applied)
  assert back(first) == Ok(tasks.Repeated)
  assert db.status(store, board, id) == tasks.Ready
  let second = db.start(store, board, id)
  let assert Ok(tasks.Applied) = db.finish(store, board, id, second)
  // The same answer to the old attempt is a late repeat, another one is stale.
  assert back(first) == Ok(tasks.Repeated)
  assert tasks.accept(store, board_id: board, task_id: id, claim_no: first)
    == Error(tasks.StaleClaim)
  assert db.status(store, board, id) == tasks.Review
}

pub fn an_unblock_needs_a_blocked_attempt_and_repeats_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres(db)
  let board = db.fresh("board")
  let id = db.task(store, board, [])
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
  assert db.status(store, board, id) == tasks.Ready
  let next = db.start(store, board, id)
  assert unblock(claim_no) == Ok(tasks.Repeated)
  assert db.status(store, board, id) == tasks.Running
  assert next == claim_no + 1
}

/// Without the board each accept sees the other parent in review, and nobody
/// frees the child.
pub fn two_parents_accepted_at_once_free_their_child_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres(db)
  let board = db.fresh("board")
  use _ <- list.each(list.repeat(Nil, 15))
  let parents = [db.reviewed(store, board), db.reviewed(store, board)]
  let child = db.task(store, board, parents)
  let accepts =
    list.map(parents, fn(parent) {
      let claim_no = db.start(store, board, parent)
      let assert Ok(tasks.Applied) = db.finish(store, board, parent, claim_no)
      fn() { tasks.accept(store, board_id: board, task_id: parent, claim_no:) }
    })
  assert db.at_once(accepts) == [Ok(tasks.Applied), Ok(tasks.Applied)]
  assert db.status(store, board, child) == tasks.Ready
}

/// The twin of the deadlock test of `finish` in `create_postgres_test`. The
/// board lock of `accept` itself is guarded by the two parents above.
pub fn a_create_and_an_accept_above_its_parents_do_not_deadlock_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres(db)
  let board = db.fresh("board")
  use _ <- list.each(list.repeat(Nil, 20))
  let upper = db.reviewed(store, board)
  // Sorts before `upper`, so the create locks it first.
  let lower = db.fresh("a")
  assert db.create(store, board, lower, [upper]) == Ok(tasks.Applied)
  let claim_no = db.start(store, board, upper)
  let assert Ok(tasks.Applied) = db.finish(store, board, upper, claim_no)
  assert db.at_once([
      fn() { tasks.accept(store, board_id: board, task_id: upper, claim_no:) },
      fn() { db.create(store, board, db.fresh("task"), [upper, lower]) },
    ])
    == [Ok(tasks.Applied), Ok(tasks.Applied)]
}
