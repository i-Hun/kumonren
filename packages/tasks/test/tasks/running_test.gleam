import gleam/option.{Some}
import tasks/checks
import tasks/domain

pub fn running_tasks_need_a_nonempty_assignee_test() -> Nil {
  assert checks.check_assignee(Some("")) == Error(domain.Invalid("assignee"))
}
