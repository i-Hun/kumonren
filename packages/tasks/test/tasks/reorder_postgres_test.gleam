import audit
import gleam/list
import gleam/option.{Some}
import task_assignments
import task_erasure
import tasks
import tasks/database
import tasks/database/sql

fn ids(store: tasks.Store, board: String) -> List(String) {
  let assert Ok(all) = tasks.list_board(store, board_id: board)
  list.map(all, fn(task) { task.task_id })
}

pub fn personal_drafts_have_their_own_order_even_when_ready_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("person/owner")
  let a = database.task(store, board, [])
  let b = database.task(store, board, [])
  let plan = database.task(store, board, [])
  list.each([a, b], fn(id) {
    let assert Ok(_) =
      database.assign(
        store,
        board,
        id,
        0,
        Some("draft"),
        task_assignments.no_review,
      )
    Nil
  })
  assert tasks.reorder(store, board, b, "draft", a, "before", "move")
    == Ok(tasks.Applied)
  assert ids(store, board) == [b, a, plan]
  assert tasks.reorder(store, board, a, "todo", plan, "after", "mix")
    == Error(tasks.NotAllowed)
  assert tasks.reorder(store, board, plan, "draft", a, "before", "mix")
    == Error(tasks.NotAllowed)
}

pub fn waiting_and_ready_cards_share_one_durable_order_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let a = database.task(store, board, [])
  let b = database.task(store, board, [])
  let c = database.task(store, board, [a])
  let d = database.task(store, board, [])
  let other = tasks.postgres(database)
  assert tasks.reorder(store, board, c, "todo", a, "before", "first")
    == Ok(tasks.Applied)
  assert ids(other, board) == [c, a, b, d]
  assert tasks.reorder(other, board, c, "todo", b, "after", "second")
    == Ok(tasks.Applied)
  assert ids(store, board) == [a, b, c, d]
  assert database.status(store, board, c) == tasks.Todo
  assert database.get(store, board, c).parents == [a]
  database.complete(store, board, a)
  assert database.status(store, board, c) == tasks.Ready
  assert ids(other, board) == [b, c, d, a]
}

pub fn a_late_retry_never_rewinds_a_newer_move_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let a = database.task(store, board, [])
  let b = database.task(store, board, [])
  let c = database.task(store, board, [])
  let move = fn() { tasks.reorder(store, board, a, "todo", c, "after", "one") }
  assert move() == Ok(tasks.Applied)
  assert ids(store, board) == [b, c, a]
  assert tasks.reorder(store, board, a, "todo", b, "before", "two")
    == Ok(tasks.Applied)
  assert move() == Ok(tasks.Repeated)
  assert ids(store, board) == [a, b, c]
  let _ = database.start(store, board, a)
  assert move() == Ok(tasks.Repeated)
  assert tasks.reorder(store, board, b, "todo", c, "after", "one")
    == Error(tasks.IdReused)
  assert tasks.reorder(store, board, a, "todo", b, "after", "one")
    == Error(tasks.IdReused)
  assert tasks.reorder(store, board, a, "todo", c, "before", "one")
    == Error(tasks.IdReused)
  assert tasks.reorder(store, board, a, "running", c, "after", "one")
    == Error(tasks.IdReused)
}

pub fn both_cards_must_still_be_on_the_named_board_and_column_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let a = database.task(store, board, [])
  let b = database.task(store, board, [])
  let other = database.task(store, database.fresh("board"), [])
  let move = fn(task, anchor) {
    tasks.reorder(store, board, task, "todo", anchor, "before", "key")
  }
  assert move(a, other) == Error(tasks.UnknownTask)
  assert move(other, a) == Error(tasks.UnknownTask)
  assert move(b, database.fresh("missing")) == Error(tasks.UnknownTask)
  assert tasks.reorder(
      store,
      database.fresh("unknown"),
      a,
      "todo",
      b,
      "before",
      "key",
    )
    == Error(tasks.UnknownTask)
  let _ = database.start(store, board, b)
  assert move(b, a) == Error(tasks.NotAllowed)
  assert move(a, b) == Error(tasks.NotAllowed)
  let _ = database.start(store, board, a)
  assert move(b, a) == Error(tasks.NotAllowed)
  assert tasks.reorder(store, board, b, "running", a, "before", "key")
    == Ok(tasks.Applied)
  assert ids(store, board) == [b, a]
}

pub fn a_move_waits_for_an_anchor_that_is_leaving_the_column_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let a = database.task(store, board, [])
  let b = database.task(store, board, [])
  let change = fn(transaction) { sql.force_status(transaction, a, "cancelled") }
  assert database.while_changed(database, change, fn() {
      tasks.reorder(store, board, b, "todo", a, "before", "key")
    })
    == Error(tasks.NotAllowed)
}

pub fn simultaneous_moves_preserve_both_edits_and_apply_a_retry_once_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let a = database.task(store, board, [])
  let b = database.task(store, board, [])
  let c = database.task(store, board, [])
  let d = database.task(store, board, [])
  let one = fn() { tasks.reorder(store, board, c, "todo", a, "before", "one") }
  let two = fn() { tasks.reorder(store, board, b, "todo", d, "after", "two") }
  let answers = database.at_once([one, two, one])
  assert list.count(answers, fn(answer) { answer == Ok(tasks.Applied) }) == 2
  assert list.count(answers, fn(answer) { answer == Ok(tasks.Repeated) }) == 1
  assert ids(store, board) == [c, a, d, b]
}

pub fn changing_columns_does_not_take_a_rank_from_the_other_column_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let a = database.task(store, board, [])
  let b = database.task(store, board, [])
  let c = database.task(store, board, [])
  assert tasks.reorder(store, board, c, "todo", a, "before", "one")
    == Ok(tasks.Applied)
  database.complete(store, board, c)
  database.complete(store, board, b)
  database.complete(store, board, a)
  assert ids(store, board) == [c, b, a]
  assert tasks.reorder(store, board, a, "done", b, "before", "two")
    == Ok(tasks.Applied)
  assert ids(store, board) == [c, a, b]
}

pub fn the_move_and_its_receipt_need_their_audit_entry_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let a = database.task(store, board, [])
  let b = database.task(store, board, [])
  let move = fn(store) {
    tasks.reorder(store, board, b, "todo", a, "before", "key")
  }
  let broken = tasks.postgres_recorded(database, actor: audit.Person("bad id"))
  let assert Error(tasks.Failed(_)) = move(broken)
  assert ids(store, board) == [a, b]
  assert move(store) == Ok(tasks.Applied)
  let assert Ok(Nil) = task_erasure.board(database, board_id: board)
  assert ids(store, board) == []
  assert move(store) == Error(tasks.UnknownTask)
}
