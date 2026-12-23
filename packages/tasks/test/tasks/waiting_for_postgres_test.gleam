import gleam/list
import gleam/string
import tasks
import tasks/db.{fresh, task, with_db}

fn waiting(store: tasks.Store, board: String, id: String) -> List(String) {
  let assert Ok(found) = tasks.waiting_for(store, board_id: board, task_id: id)
  found
}

pub fn only_tasks_that_have_not_started_wait_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  let parent = task(store, board, [])
  let first = task(store, board, [parent])
  let second = task(store, board, [parent])
  let dropped = task(store, board, [parent])
  let assert Ok(tasks.Applied) =
    tasks.cancel(store, board_id: board, task_id: dropped)
  assert waiting(store, board, parent)
    == list.sort([first, second], string.compare)
  assert waiting(store, board, first) == []
  assert waiting(store, fresh("board"), parent) == []
}

/// Unlike `list`, this has no limit.
pub fn every_waiting_task_is_found_test() {
  use db <- with_db
  let store = tasks.postgres(db)
  let board = fresh("board")
  let parent = task(store, board, [])
  list.each(list.repeat(Nil, 101), fn(_) { task(store, board, [parent]) })
  assert list.length(waiting(store, board, parent)) == 101
}
