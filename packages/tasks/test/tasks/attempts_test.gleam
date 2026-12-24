import tasks/attempts/handler
import tasks/domain
import tasks/fake
import tasks/ports

pub fn a_bad_task_id_never_reaches_the_store_test() -> Nil {
  assert handler.handle(fake.unreachable(), "b", "")
    == Error(ports.Refused(domain.Invalid("task_id")))
}
