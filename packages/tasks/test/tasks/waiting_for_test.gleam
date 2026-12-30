import tasks/checks
import tasks/domain

pub fn an_empty_board_id_or_task_id_with_spaces_is_refused_test() -> Nil {
  assert checks.check_task("", "t") == Error(domain.Invalid("board_id"))
  assert checks.check_task("b", "t t") == Error(domain.Invalid("task_id"))
}
