import gleam/list
import tasks
import tasks/db

fn ids(store: tasks.Store, board: String) -> List(String) {
  let assert Ok(found) = tasks.list(store, board_id: board)
  list.map(found, fn(task) { task.task_id })
}

pub fn open_tasks_come_first_then_closed_ones_newest_first_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres(db)
  let board = db.fresh("board")
  let first = db.task(store, board, [])
  let finished = db.task(store, board, [])
  let second = db.task(store, board, [first])
  let dropped = db.task(store, board, [])
  let third = db.task(store, board, [])
  db.complete(store, board, finished)
  let assert Ok(tasks.Applied) =
    tasks.cancel(store, board_id: board, task_id: dropped)
  assert ids(store, board) == [first, second, third, dropped, finished]
  let assert Ok([_, child, ..]) = tasks.list(store, board_id: board)
  assert child == db.get(store, board, second)
  assert child.parents == [first]
  assert child.status == tasks.Todo
}

pub fn tasks_of_another_board_never_appear_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres(db)
  let board = db.fresh("board")
  let mine = db.task(store, board, [])
  let _ = db.task(store, db.fresh("board"), [])
  assert ids(store, board) == [mine]
  assert ids(store, db.fresh("board")) == []
}

pub fn a_list_holds_at_most_a_hundred_tasks_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres(db)
  let board = db.fresh("board")
  list.each(list.repeat(Nil, 101), fn(_) { db.task(store, board, []) })
  assert list.length(ids(store, board)) == 100
}
