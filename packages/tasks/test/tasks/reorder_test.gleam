import gleam/list
import tasks
import tasks/fake

pub fn invalid_moves_do_not_reach_the_store_test() -> Nil {
  let store = fake.unreachable()
  assert tasks.reorder(store, "", "t", "todo", "a", "after", "key")
    == Error(tasks.Invalid("board_id"))
  assert tasks.reorder(store, "b", "t t", "todo", "a", "after", "key")
    == Error(tasks.Invalid("task_id"))
  assert tasks.reorder(store, "b", "t", "ready", "a", "after", "key")
    == Error(tasks.Invalid("column"))
  assert tasks.reorder(store, "b", "t", "todo", "a", "left", "key")
    == Error(tasks.Invalid("side"))
  assert tasks.reorder(store, "b", "t", "todo", "a", "after", "")
    == Error(tasks.Invalid("request_key"))
  use anchor <- list.each(["t", "", "a b"])
  assert tasks.reorder(store, "b", "t", "todo", anchor, "after", "key")
    == Error(tasks.Invalid("anchor"))
}
