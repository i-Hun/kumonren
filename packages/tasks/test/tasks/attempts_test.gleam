import tasks/checks
import tasks/domain

pub fn attempts_need_a_task_id_test() -> Nil {
  assert checks.check_task("b", "") == Error(domain.Invalid("task_id"))
}
