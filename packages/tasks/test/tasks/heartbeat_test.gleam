import tasks/domain.{Attempt}
import tasks/fake
import tasks/heartbeat/handler
import tasks/ports

pub fn a_bad_heartbeat_never_reaches_the_store_test() -> Nil {
  let store = fake.unreachable()
  assert handler.handle(store, Attempt("b", "", 1), 60)
    == Error(ports.Refused(domain.Invalid("task_id")))
  assert handler.handle(store, Attempt("b", "t", 1), 0)
    == Error(ports.Refused(domain.Invalid("ttl_seconds")))
  assert handler.handle(store, Attempt("b", "t", 1), 60) == Error(fake.called)
}
