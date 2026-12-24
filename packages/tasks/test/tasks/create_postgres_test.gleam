import gleam/list
import gleam/option
import tasks
import tasks/db.{at_once, create, fresh, get, status, task, with_db}

pub fn a_task_is_ready_unless_a_parent_is_unfinished_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  let done = task(store, board, [])
  db.complete(store, board, done)
  let open = task(store, board, [])
  assert status(store, board, open) == tasks.Ready
  assert status(store, board, task(store, board, [done])) == tasks.Ready
  let child = task(store, board, [done, open])
  assert status(store, board, child) == tasks.Todo
  assert list.length(get(store, board, child).parents) == 2
}

pub fn the_same_create_is_repeated_and_other_content_is_refused_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  let first = task(store, board, [])
  let second = task(store, board, [])
  let id = fresh("task")
  assert create(store, board, id, [first, second]) == Ok(tasks.Applied)
  assert create(store, board, id, [second, first, second]) == Ok(tasks.Repeated)
  assert create(store, board, id, [first]) == Error(tasks.IdReused)
  assert create(store, fresh("board"), id, [first, second])
    == Error(tasks.IdReused)
  let other = fn(title, body, review_required) {
    tasks.create(
      store,
      board_id: board,
      task_id: id,
      title:,
      body:,
      review_required:,
      parents: [first, second],
      assignee: option.None,
    )
  }
  assert other("Other", "Body", False) == Error(tasks.IdReused)
  assert other("Title", "Other", False) == Error(tasks.IdReused)
  assert other("Title", "Body", True) == Error(tasks.IdReused)
  // A link removed later does not change what the request was.
  assert tasks.unlink(store, board_id: board, parent_id: first, child_id: id)
    == Ok(tasks.Applied)
  assert create(store, board, id, [first, second]) == Ok(tasks.Repeated)
}

pub fn equal_creates_at_once_are_one_task_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  let id = fresh("task")
  let answers = at_once(list.repeat(fn() { create(store, board, id, []) }, 10))
  assert list.count(answers, fn(answer) { answer == Ok(tasks.Applied) }) == 1
  assert list.count(answers, fn(answer) { answer == Ok(tasks.Repeated) }) == 9
}

pub fn a_missing_parent_writes_nothing_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  let other = fresh("board")
  let here = task(store, board, [])
  let there = task(store, other, [])
  let id = fresh("task")
  assert create(store, board, id, [here, there]) == Error(tasks.UnknownTask)
  assert tasks.get(store, board_id: board, task_id: id)
    == Error(tasks.UnknownTask)
}

pub fn a_parent_finishing_during_a_create_leaves_no_child_waiting_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  use _ <- list.each(list.repeat(Nil, 20))
  let parent = task(store, board, [])
  let claim_no = db.start(store, board, parent)
  let child = fresh("task")
  let answers =
    at_once([
      fn() { db.finish(store, board, parent, claim_no) },
      fn() { create(store, board, child, [parent]) },
    ])
  assert answers == [Ok(tasks.Applied), Ok(tasks.Applied)]
  assert status(store, board, child) == tasks.Ready
}

/// The new child locks the keys of both parents, while the finish of the first
/// one changes the second one, its child. The two must not wait for each other.
pub fn a_create_and_a_finish_above_its_parents_do_not_deadlock_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  use _ <- list.each(list.repeat(Nil, 20))
  // The lower parent sorts first, so the create locks it first.
  let upper = fresh("b")
  let lower = fresh("a")
  assert create(store, board, upper, []) == Ok(tasks.Applied)
  assert create(store, board, lower, [upper]) == Ok(tasks.Applied)
  let claim_no = db.start(store, board, upper)
  assert at_once([
      fn() { db.finish(store, board, upper, claim_no) },
      fn() { create(store, board, fresh("task"), [upper, lower]) },
    ])
    == [Ok(tasks.Applied), Ok(tasks.Applied)]
}
