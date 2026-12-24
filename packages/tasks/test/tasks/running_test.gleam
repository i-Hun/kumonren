import tasks/domain
import tasks/fake
import tasks/ports
import tasks/running/handler

pub fn a_bad_assignee_never_reaches_the_store_test() -> Nil {
  assert handler.handle(fake.unreachable(), "")
    == Error(ports.Refused(domain.Invalid("assignee")))
}
