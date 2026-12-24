import gleam/list
import gleam/option.{None, Some}
import pog
import tasks
import tasks/assign/sql as assign_sql
import tasks/db.{assign, fresh, reviewed, start, status, task, with_db}
import tasks/db/sql

const a = Some("person/a")

const b = Some("person/b")

const c = Some("person/c")

fn create_reviewed(
  store: tasks.Store,
  board: String,
  id: String,
  review_required: Bool,
) -> Result(tasks.Outcome, tasks.Refusal) {
  tasks.create(
    store,
    board_id: board,
    task_id: id,
    title: "Title",
    body: "Body",
    review_required:,
    parents: [],
    assignee: None,
  )
}

pub fn a_repeated_create_compares_the_first_review_rule_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  let id = fresh("task")
  assert create_reviewed(store, board, id, True) == Ok(tasks.Applied)
  assert assign(store, board, id, None, None, False) == Ok(tasks.Applied)
  assert create_reviewed(store, board, id, True) == Ok(tasks.Repeated)
  assert create_reviewed(store, board, id, False) == Error(tasks.IdReused)
}

pub fn a_create_by_an_old_hub_is_compared_with_the_present_rule_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  use rule <- list.each([True, False])
  let id = fresh("task")
  assert create_reviewed(store, board, id, rule) == Ok(tasks.Applied)
  let assert Ok(pog.Returned(count: 1, ..)) = sql.forget_created_review(db, id)
  assert create_reviewed(store, board, id, rule) == Ok(tasks.Repeated)
  assert create_reviewed(store, board, id, !rule) == Error(tasks.IdReused)
}

pub fn only_the_review_rule_may_change_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  let id = task(store, board, [])
  assert assign(store, board, id, None, a, False) == Ok(tasks.Applied)
  assert assign(store, board, id, a, a, True) == Ok(tasks.Applied)
  assert db.get(store, board, id).review_required
  assert db.get(store, board, id).assignee == a
}

pub fn a_blocked_task_is_not_assigned_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  let id = task(store, board, [])
  let assert Ok(tasks.Applied) =
    tasks.block(
      store,
      board_id: board,
      task_id: id,
      claim_no: start(store, board, id),
      reason: tasks.NeedsInput,
      note: "why",
    )
  assert assign(store, board, id, None, a, False) == Error(tasks.NotAllowed)
}

pub fn a_cancelled_task_is_not_assigned_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  let id = task(store, board, [])
  let assert Ok(tasks.Applied) =
    tasks.cancel(store, board_id: board, task_id: id)
  assert assign(store, board, id, None, a, False) == Error(tasks.NotAllowed)
}

pub fn a_task_in_review_or_done_is_not_assigned_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  let id = reviewed(store, board)
  db.complete(store, board, id)
  assert status(store, board, id) == tasks.Review
  assert assign(store, board, id, None, a, True) == Error(tasks.NotAllowed)
  assert assign(store, board, id, None, None, False) == Error(tasks.NotAllowed)
  let assert Ok(tasks.Applied) =
    tasks.accept(store, board_id: board, task_id: id, claim_no: 1)
  assert assign(store, board, id, None, a, True) == Error(tasks.NotAllowed)
}

pub fn a_late_retry_never_overwrites_a_newer_assignment_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  let id = task(store, board, [])
  assert assign(store, board, id, None, a, True) == Ok(tasks.Applied)
  assert assign(store, board, id, a, b, False) == Ok(tasks.Applied)
  assert assign(store, board, id, a, b, False) == Ok(tasks.Repeated)
  assert assign(store, board, id, b, c, True) == Ok(tasks.Applied)
  assert assign(store, board, id, a, b, False) == Error(tasks.NotAllowed)
  assert db.get(store, board, id).assignee == c
  assert db.get(store, board, id).review_required
}

/// Without the row lock both calls read the assignee before the other commits.
pub fn an_assignment_and_a_claim_see_a_change_that_commits_meanwhile_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  let given_to_b = fn(id) {
    fn(tx) { assign_sql.set_assignee(tx, id, "person/b", False) }
  }
  let id = task(store, board, [])
  assert db.while_changed(db, given_to_b(id), fn() {
      assign(store, board, id, None, c, False)
    })
    == Error(tasks.NotAllowed)
  assert db.get(store, board, id).assignee == b
  let id = task(store, board, [])
  assert db.while_changed(db, given_to_b(id), fn() {
      db.claim(store, board, id, fresh("key"))
    })
    == Error(tasks.NotAllowed)
  assert status(store, board, id) == tasks.Ready
}
