import tasks/checks
import tasks/domain

pub fn empty_board_or_task_ids_are_refused_test() -> Nil {
  assert checks.check_task("", "t") == Error(domain.Invalid("board_id"))
  assert checks.check_task("b", "") == Error(domain.Invalid("task_id"))
}
