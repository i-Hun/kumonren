import gleam/list
import tasks/domain
import tasks/reorder/request.{Reorder}

pub fn a_move_refuses_bad_values_test() -> Nil {
  let move = Reorder("b", "t", "todo", "a", "after", "key")
  assert request.validate(Reorder(..move, board_id: ""))
    == Error(domain.Invalid("board_id"))
  assert request.validate(Reorder(..move, task_id: "t t"))
    == Error(domain.Invalid("task_id"))
  assert request.validate(Reorder(..move, column: "ready"))
    == Error(domain.Invalid("column"))
  assert request.validate(Reorder(..move, side: "left"))
    == Error(domain.Invalid("side"))
  assert request.validate(Reorder(..move, request_key: ""))
    == Error(domain.Invalid("request_key"))
  use anchor <- list.each(["t", "", "a b"])
  assert request.validate(Reorder(..move, anchor:))
    == Error(domain.Invalid("anchor"))
}
