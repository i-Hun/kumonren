import gleam/list
import tasks
import tasks/database

fn ids(store: tasks.Store, board: String) -> List(String) {
  let assert Ok(found) = tasks.list(store, board_id: board)
  list.map(found, fn(task) { task.task_id })
}

pub fn open_tasks_come_first_then_closed_ones_newest_first_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let first = database.task(store, board, [])
  let finished = database.task(store, board, [])
  let second = database.task(store, board, [first])
  let dropped = database.task(store, board, [])
  let third = database.task(store, board, [])
  database.complete(store, board, finished)
  let assert Ok(tasks.Applied) =
    tasks.cancel(store, board_id: board, task_id: dropped)
  assert ids(store, board) == [first, second, third, dropped, finished]
  let assert Ok([_, child, ..]) = tasks.list(store, board_id: board)
  assert child == database.get(store, board, second)
  assert child.parents == [first]
  assert child.status == tasks.Todo
}

pub fn tasks_of_another_board_never_appear_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let mine = database.task(store, board, [])
  let _ = database.task(store, database.fresh("board"), [])
  assert ids(store, board) == [mine]
  assert ids(store, database.fresh("board")) == []
}

pub fn only_the_short_list_stops_at_a_hundred_tasks_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let first =
    list.map(list.repeat(Nil, 100), fn(_) { database.task(store, board, []) })
  let last = database.task(store, board, [])
  assert ids(store, board) == first
  let assert Ok(all) = tasks.list_board(store, board_id: board)
  assert list.map(all, fn(task) { task.task_id }) == list.append(first, [last])
  let assert [anchor, ..] = first
  assert tasks.reorder(store, board, last, "todo", anchor, "before", "key")
    == Ok(tasks.Applied)
  let assert Ok(moved) = tasks.list_board(store, board_id: board)
  assert list.map(moved, fn(task) { task.task_id }) == [last, ..first]
}
