//// Plans of a personal board on PostgreSQL.

import gleam/option.{None}
import pog
import task_erasure
import task_plans
import tasks
import tasks/database

/// A project with one part, held. Ids come in that order.
fn held_plan(
  db: pog.Connection,
  board: String,
) -> #(tasks.Store, String, String) {
  let store = tasks.postgres(db)
  let part = database.task(store, board, [])
  let project = database.task(store, board, [part])
  assert task_plans.join(db, part, project, True) == Ok(Nil)
  assert task_plans.join(db, project, project, True) == Ok(Nil)
  #(store, project, part)
}

fn status(store: tasks.Store, board: String, task: String) -> tasks.Status {
  let assert Ok(found) = tasks.get(store, board, task)
  found.status
}

pub fn a_started_plan_is_held_no_longer_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("person/plan")
  let #(_, project, part) = held_plan(db, board)
  assert task_plans.held(db, board)
    == Ok([task_plans.Held(project, "Title", [part, project])])
  assert task_plans.start(db, board, project) == Ok(Nil)
  assert task_plans.start(db, board, project) == Ok(Nil)
  assert task_plans.held(db, board) == Ok([])
}

pub fn cancelling_a_project_spares_a_finished_part_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("person/plan")
  let #(store, project, part) = held_plan(db, board)
  let other = database.task(store, board, [])
  let assert Ok(lease) =
    tasks.claim(store, board, other, "w", database.fresh("c"), 60, None)
  let assert Ok(_) =
    tasks.finish(store, board, other, lease.claim_no, result: None)
  assert task_plans.join(db, other, project, True) == Ok(Nil)
  assert tasks.cancel(store, board, project) == Ok(tasks.Applied)
  assert status(store, board, part) == tasks.Cancelled
  assert status(store, board, other) == tasks.Done
}

pub fn erasing_a_board_removes_its_plan_setting_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("person/plan")
  assert task_plans.asks(db, board) == Ok(True)
  assert task_plans.set_asks(db, board, False) == Ok(Nil)
  assert task_plans.asks(db, board) == Ok(False)
  assert task_erasure.board(db, board) == Ok(Nil)
  assert task_plans.asks(db, board) == Ok(True)
}
