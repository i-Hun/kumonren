import gleam/list
import gleam/option
import task_assignments
import tasks
import tasks/db

pub fn a_task_is_ready_unless_a_parent_is_unfinished_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres(db)
  let board = db.fresh("board")
  let done = db.task(store, board, [])
  db.complete(store, board, done)
  let open = db.task(store, board, [])
  assert db.status(store, board, open) == tasks.Ready
  assert db.status(store, board, db.task(store, board, [done])) == tasks.Ready
  let child = db.task(store, board, [done, open])
  assert db.status(store, board, child) == tasks.Todo
  assert list.length(db.get(store, board, child).parents) == 2
}

pub fn the_same_create_is_repeated_and_other_content_is_refused_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres(db)
  let board = db.fresh("board")
  let first = db.task(store, board, [])
  let second = db.task(store, board, [])
  let id = db.fresh("task")
  assert db.create(store, board, id, [first, second]) == Ok(tasks.Applied)
  assert db.create(store, board, id, [second, first, second])
    == Ok(tasks.Repeated)
  assert db.create(store, board, id, [first]) == Error(tasks.IdReused)
  assert db.create(store, db.fresh("board"), id, [first, second])
    == Error(tasks.IdReused)
  let other = fn(title, body, acceptance) {
    tasks.create(
      store,
      board_id: board,
      task_id: id,
      title:,
      body:,
      acceptance:,
      parents: [first, second],
      assignee: option.None,
    )
  }
  assert other("Other", "Body", task_assignments.no_review)
    == Error(tasks.IdReused)
  assert other("Title", "Other", task_assignments.no_review)
    == Error(tasks.IdReused)
  assert other("Title", "Body", task_assignments.needs_review)
    == Error(tasks.IdReused)
  // A link removed later does not change what the request was.
  assert tasks.unlink(store, board_id: board, parent_id: first, child_id: id)
    == Ok(tasks.Applied)
  assert db.create(store, board, id, [first, second]) == Ok(tasks.Repeated)
}

pub fn equal_creates_at_once_are_one_task_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres(db)
  let board = db.fresh("board")
  let id = db.fresh("task")
  let answers =
    db.at_once(list.repeat(fn() { db.create(store, board, id, []) }, 10))
  assert list.count(answers, fn(answer) { answer == Ok(tasks.Applied) }) == 1
  assert list.count(answers, fn(answer) { answer == Ok(tasks.Repeated) }) == 9
}

pub fn a_missing_parent_writes_nothing_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres(db)
  let board = db.fresh("board")
  let other = db.fresh("board")
  let here = db.task(store, board, [])
  let there = db.task(store, other, [])
  let id = db.fresh("task")
  assert db.create(store, board, id, [here, there]) == Error(tasks.UnknownTask)
  assert tasks.get(store, board_id: board, task_id: id)
    == Error(tasks.UnknownTask)
}

pub fn a_parent_finishing_during_a_create_leaves_no_child_waiting_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres(db)
  let board = db.fresh("board")
  use _ <- list.each(list.repeat(Nil, 20))
  let parent = db.task(store, board, [])
  let claim_no = db.start(store, board, parent)
  let child = db.fresh("task")
  let answers =
    db.at_once([
      fn() { db.finish(store, board, parent, claim_no) },
      fn() { db.create(store, board, child, [parent]) },
    ])
  assert answers == [Ok(tasks.Applied), Ok(tasks.Applied)]
  assert db.status(store, board, child) == tasks.Ready
}

/// The new child locks the keys of both parents, while the finish of the first
/// one changes the second one, its child. The two must not wait for each other.
pub fn a_create_and_a_finish_above_its_parents_do_not_deadlock_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres(db)
  let board = db.fresh("board")
  use _ <- list.each(list.repeat(Nil, 20))
  // The lower parent sorts first, so the create locks it first.
  let upper = db.fresh("b")
  let lower = db.fresh("a")
  assert db.create(store, board, upper, []) == Ok(tasks.Applied)
  assert db.create(store, board, lower, [upper]) == Ok(tasks.Applied)
  let claim_no = db.start(store, board, upper)
  assert db.at_once([
      fn() { db.finish(store, board, upper, claim_no) },
      fn() { db.create(store, board, db.fresh("task"), [upper, lower]) },
    ])
    == [Ok(tasks.Applied), Ok(tasks.Applied)]
}
