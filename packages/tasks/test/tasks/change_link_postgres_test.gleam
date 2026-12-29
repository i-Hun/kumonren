import gleam/list
import pog
import tasks
import tasks/database
import tasks/database/sql

fn link(
  store: tasks.Store,
  board: String,
  parent: String,
  child: String,
) -> Result(tasks.Outcome, tasks.Refusal) {
  tasks.link(store, board_id: board, parent_id: parent, child_id: child)
}

fn unlink(
  store: tasks.Store,
  board: String,
  parent: String,
  child: String,
) -> Result(tasks.Outcome, tasks.Refusal) {
  tasks.unlink(store, board_id: board, parent_id: parent, child_id: child)
}

pub fn the_child_follows_its_links_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let parent = database.task(store, board, [])
  let child = database.task(store, board, [])
  assert link(store, board, parent, child) == Ok(tasks.Applied)
  assert link(store, board, parent, child) == Ok(tasks.Repeated)
  assert database.status(store, board, child) == tasks.Todo
  assert database.get(store, board, child).parents == [parent]
  assert unlink(store, board, parent, child) == Ok(tasks.Applied)
  assert unlink(store, board, parent, child) == Ok(tasks.Repeated)
  assert database.status(store, board, child) == tasks.Ready
  database.complete(store, board, parent)
  assert link(store, board, parent, child) == Ok(tasks.Applied)
  assert database.status(store, board, child) == tasks.Ready
}

pub fn a_cancelled_parent_is_not_done_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let parent = database.task(store, board, [])
  let child = database.task(store, board, [parent])
  assert tasks.cancel(store, board_id: board, task_id: parent)
    == Ok(tasks.Applied)
  assert database.status(store, board, child) == tasks.Todo
  assert unlink(store, board, parent, child) == Ok(tasks.Applied)
  assert database.status(store, board, child) == tasks.Ready
}

pub fn a_cycle_is_refused_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let first = database.task(store, board, [])
  let second = database.task(store, board, [first])
  let third = database.task(store, board, [second])
  assert link(store, board, first, first) == Error(tasks.Cycle)
  assert link(store, board, second, first) == Error(tasks.Cycle)
  assert link(store, board, third, first) == Error(tasks.Cycle)
  assert database.get(store, board, first).parents == []
}

pub fn a_started_child_keeps_its_links_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let done = database.task(store, board, [])
  database.complete(store, board, done)
  let other = database.task(store, board, [])
  let child = database.task(store, board, [done])
  let claim_no = database.start(store, board, child)
  assert link(store, board, other, child) == Error(tasks.NotAllowed)
  assert unlink(store, board, done, child) == Error(tasks.NotAllowed)
  // What exists or is absent already is a repeat, not a change.
  assert link(store, board, done, child) == Ok(tasks.Repeated)
  assert unlink(store, board, other, child) == Ok(tasks.Repeated)
  assert database.finish(store, board, child, claim_no) == Ok(tasks.Applied)
}

pub fn opposite_links_at_once_give_one_link_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  use _ <- list.each(list.repeat(Nil, 20))
  let a = database.task(store, board, [])
  let b = database.task(store, board, [])
  let answers =
    database.at_once([
      fn() { link(store, board, a, b) },
      fn() { link(store, board, b, a) },
    ])
  assert list.count(answers, fn(answer) { answer == Ok(tasks.Applied) }) == 1
  assert list.count(answers, fn(answer) { answer == Error(tasks.Cycle) }) == 1
}

pub fn the_table_refuses_a_broken_row_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let id = database.task(store, board, [])
  let refused_by = fn(status) {
    let assert Error(pog.ConstraintViolated(constraint:, ..)) =
      sql.force_status(database, id, status)
    constraint
  }
  assert refused_by("running") == "task_lease_only_while_running"
  assert refused_by("blocked") == "task_block_reason_only_while_blocked"
  assert refused_by("waiting") == "task_status_check"
}
