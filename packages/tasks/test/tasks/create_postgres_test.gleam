import gleam/list
import gleam/option
import task_assignments
import tasks
import tasks/database

pub fn a_task_is_ready_unless_a_parent_is_unfinished_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let done = database.task(store, board, [])
  database.complete(store, board, done)
  let open = database.task(store, board, [])
  assert database.status(store, board, open) == tasks.Ready
  assert database.status(store, board, database.task(store, board, [done]))
    == tasks.Ready
  let child = database.task(store, board, [done, open])
  assert database.status(store, board, child) == tasks.Todo
  assert list.length(database.get(store, board, child).parents) == 2
}

pub fn the_same_create_is_repeated_and_other_content_is_refused_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let first = database.task(store, board, [])
  let second = database.task(store, board, [])
  let id = database.fresh("task")
  assert database.create(store, board, id, [first, second]) == Ok(tasks.Applied)
  assert database.create(store, board, id, [second, first, second])
    == Ok(tasks.Repeated)
  assert database.create(store, board, id, [first]) == Error(tasks.IdReused)
  assert database.create(store, database.fresh("board"), id, [first, second])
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
  assert database.create(store, board, id, [first, second])
    == Ok(tasks.Repeated)
}

pub fn equal_creates_at_once_are_one_task_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let id = database.fresh("task")
  let answers =
    database.at_once(list.repeat(
      fn() { database.create(store, board, id, []) },
      10,
    ))
  assert list.count(answers, fn(answer) { answer == Ok(tasks.Applied) }) == 1
  assert list.count(answers, fn(answer) { answer == Ok(tasks.Repeated) }) == 9
}

pub fn a_missing_parent_writes_nothing_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let other = database.fresh("board")
  let here = database.task(store, board, [])
  let there = database.task(store, other, [])
  let id = database.fresh("task")
  assert database.create(store, board, id, [here, there])
    == Error(tasks.UnknownTask)
  assert tasks.get(store, board_id: board, task_id: id)
    == Error(tasks.UnknownTask)
}

pub fn a_parent_finishing_during_a_create_leaves_no_child_waiting_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  use _ <- list.each(list.repeat(Nil, 20))
  let parent = database.task(store, board, [])
  let claim_no = database.start(store, board, parent)
  let child = database.fresh("task")
  let answers =
    database.at_once([
      fn() { database.finish(store, board, parent, claim_no) },
      fn() { database.create(store, board, child, [parent]) },
    ])
  assert answers == [Ok(tasks.Applied), Ok(tasks.Applied)]
  assert database.status(store, board, child) == tasks.Ready
}

/// The new child locks the keys of both parents, while the finish of the first
/// one changes the second one, its child. The two must not wait for each other.
pub fn a_create_and_a_finish_above_its_parents_do_not_deadlock_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  use _ <- list.each(list.repeat(Nil, 20))
  // The lower parent sorts first, so the create locks it first.
  let upper = database.fresh("b")
  let lower = database.fresh("a")
  assert database.create(store, board, upper, []) == Ok(tasks.Applied)
  assert database.create(store, board, lower, [upper]) == Ok(tasks.Applied)
  let claim_no = database.start(store, board, upper)
  assert database.at_once([
      fn() { database.finish(store, board, upper, claim_no) },
      fn() {
        database.create(store, board, database.fresh("task"), [upper, lower])
      },
    ])
    == [Ok(tasks.Applied), Ok(tasks.Applied)]
}
