import tasks/checks
import tasks/domain.{Link}

pub fn a_link_needs_all_three_ids_test() -> Nil {
  assert checks.check_link(Link("", "p", "c"))
    == Error(domain.Invalid("board_id"))
  assert checks.check_link(Link("b", "", "c"))
    == Error(domain.Invalid("parent_id"))
  assert checks.check_link(Link("b", "p", ""))
    == Error(domain.Invalid("child_id"))
}

pub fn a_task_cannot_link_to_itself_test() -> Nil {
  assert checks.check_link(Link("b", "a", "a")) == Error(domain.Cycle)
}
