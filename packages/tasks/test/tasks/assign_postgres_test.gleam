import gleam/list
import gleam/option.{None, Some}
import pog
import task_assignments as assignments
import tasks
import tasks/assign/sql as assign_sql
import tasks/database
import tasks/database/sql

const a = Some("person/a")

const b = Some("person/b")

const c = Some("person/c")

fn create_reviewed(
  store: tasks.Store,
  board: String,
  id: String,
  acceptance: assignments.Acceptance,
) -> Result(tasks.Outcome, tasks.Refusal) {
  tasks.create(
    store,
    board_id: board,
    task_id: id,
    title: "Title",
    body: "Body",
    acceptance:,
    parents: [],
    assignee: None,
  )
}

pub fn a_repeated_create_compares_the_first_review_rule_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let id = database.fresh("task")
  assert create_reviewed(store, board, id, assignments.needs_review)
    == Ok(tasks.Applied)
  assert database.assign(store, board, id, 0, None, assignments.no_review)
    == Ok(tasks.Applied)
  assert create_reviewed(store, board, id, assignments.needs_review)
    == Ok(tasks.Repeated)
  assert create_reviewed(store, board, id, assignments.no_review)
    == Error(tasks.IdReused)
}

pub fn a_create_by_an_old_hub_is_compared_with_its_own_rule_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  use #(rule, other) <- list.each([
    #(assignments.needs_review, assignments.no_review),
    #(assignments.no_review, assignments.needs_review),
  ])
  let id = database.fresh("task")
  assert create_reviewed(store, board, id, rule) == Ok(tasks.Applied)
  let assert Ok(pog.Returned(count: 1, ..)) =
    sql.forget_created_review(database, id)
  assert create_reviewed(store, board, id, rule) == Ok(tasks.Repeated)
  assert create_reviewed(store, board, id, other) == Error(tasks.IdReused)
  // The first change after the upgrade keeps what the task was created with.
  assert database.assign(store, board, id, 0, None, other) == Ok(tasks.Applied)
  assert create_reviewed(store, board, id, rule) == Ok(tasks.Repeated)
  assert create_reviewed(store, board, id, other) == Error(tasks.IdReused)
}

pub fn a_chosen_person_check_is_kept_and_belongs_to_the_request_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let id = database.fresh("task")
  let create = create_reviewed(_, board, id, assignments.needs_review)
  let choose = fn() {
    assignments.with_person_check(database, "ann", board, id, create)
  }
  assert choose() == Ok(tasks.Applied)
  assert choose() == Ok(tasks.Repeated)
  assert database.assign(store, board, id, 0, a, assignments.no_review)
    == Ok(tasks.Applied)
  assert assignments.person_checks(database, board, id) == Ok(True)
  let other = database.fresh("task")
  assert create_reviewed(store, board, other, assignments.needs_review)
    == Ok(tasks.Applied)
  assert assignments.person_checks(database, board, other) == Ok(False)
  let late = create_reviewed(_, board, other, assignments.needs_review)
  assert assignments.with_person_check(database, "ann", board, other, late)
    == Error(tasks.IdReused)
}

pub fn only_the_review_rule_may_change_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let id = database.task(store, board, [])
  assert database.assign(store, board, id, 0, a, assignments.no_review)
    == Ok(tasks.Applied)
  assert database.assign(store, board, id, 1, a, assignments.needs_review)
    == Ok(tasks.Applied)
  assert database.get(store, board, id).acceptance == assignments.needs_review
  assert database.get(store, board, id).assignee == a
}

pub fn a_blocked_task_is_not_assigned_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let id = database.task(store, board, [])
  let assert Ok(tasks.Applied) =
    tasks.block(
      store,
      board_id: board,
      task_id: id,
      claim_no: database.start(store, board, id),
      reason: tasks.NeedsInput,
      note: "why",
    )
  assert database.assign(store, board, id, 0, a, assignments.no_review)
    == Error(tasks.NotAllowed)
}

pub fn a_cancelled_task_is_not_assigned_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let id = database.task(store, board, [])
  let assert Ok(tasks.Applied) =
    tasks.cancel(store, board_id: board, task_id: id)
  assert database.assign(store, board, id, 0, a, assignments.no_review)
    == Error(tasks.NotAllowed)
}

pub fn a_task_in_review_or_done_is_not_assigned_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let id = database.reviewed(store, board)
  database.complete(store, board, id)
  assert database.status(store, board, id) == tasks.Review
  assert database.assign(store, board, id, 0, a, assignments.needs_review)
    == Error(tasks.NotAllowed)
  assert database.assign(store, board, id, 0, None, assignments.no_review)
    == Error(tasks.NotAllowed)
  let assert Ok(tasks.Applied) =
    tasks.accept(store, board_id: board, task_id: id, claim_no: 1)
  assert database.assign(store, board, id, 0, a, assignments.needs_review)
    == Error(tasks.NotAllowed)
}

pub fn a_late_retry_never_overwrites_a_newer_assignment_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let id = database.task(store, board, [])
  assert database.get(store, board, id).assignment_no == 0
  assert database.assign(store, board, id, 0, a, assignments.needs_review)
    == Ok(tasks.Applied)
  assert database.assign(store, board, id, 1, b, assignments.no_review)
    == Ok(tasks.Applied)
  assert database.assign(store, board, id, 1, b, assignments.no_review)
    == Ok(tasks.Repeated)
  assert database.get(store, board, id).assignment_no == 2
  assert database.assign(store, board, id, 2, a, assignments.needs_review)
    == Ok(tasks.Applied)
  assert database.assign(store, board, id, 1, b, assignments.no_review)
    == Error(tasks.NotAllowed)
  let assert Ok([listed]) = tasks.list(store, board_id: board)
  assert listed == database.get(store, board, id)
  assert listed.assignment_no == 3
  assert listed.assignee == a
  assert listed.acceptance == assignments.needs_review
}

pub fn a_late_retry_never_switches_the_review_off_again_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let id = database.reviewed(store, board)
  assert database.assign(store, board, id, 0, None, assignments.no_review)
    == Ok(tasks.Applied)
  assert database.assign(store, board, id, 1, None, assignments.needs_review)
    == Ok(tasks.Applied)
  assert database.assign(store, board, id, 0, None, assignments.no_review)
    == Error(tasks.NotAllowed)
  assert database.get(store, board, id).acceptance == assignments.needs_review
}

/// Without the row lock both calls read the task before the other commits.
pub fn an_assignment_and_a_claim_see_a_change_that_commits_meanwhile_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let given_to_b = fn(id) {
    fn(transaction) {
      assign_sql.set_assignee(transaction, id, "person/b", False)
    }
  }
  let id = database.task(store, board, [])
  assert database.while_changed(database, given_to_b(id), fn() {
      database.assign(store, board, id, 0, c, assignments.no_review)
    })
    == Error(tasks.NotAllowed)
  assert database.get(store, board, id).assignee == b
  let id = database.task(store, board, [])
  assert database.while_changed(database, given_to_b(id), fn() {
      database.claim(store, board, id, database.fresh("key"))
    })
    == Error(tasks.NotAllowed)
  assert database.status(store, board, id) == tasks.Ready
}
