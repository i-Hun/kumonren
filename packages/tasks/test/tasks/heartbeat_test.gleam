import tasks/checks
import tasks/domain.{Attempt}

pub fn a_heartbeat_needs_a_task_id_test() -> Nil {
  assert checks.check_attempt(Attempt("b", "", 1))
    == Error(domain.Invalid("task_id"))
}

pub fn a_heartbeat_needs_a_positive_ttl_test() -> Nil {
  assert checks.check_ttl(0) == Error(domain.Invalid("ttl_seconds"))
}
