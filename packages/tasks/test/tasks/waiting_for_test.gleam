import tasks/domain
import tasks/fake
import tasks/ports
import tasks/waiting_for/handler

pub fn bad_identifiers_never_reach_the_store_test() -> Nil {
  let store = fake.unreachable()
  assert handler.handle(store, "", "t")
    == Error(ports.Refused(domain.Invalid("board_id")))
  assert handler.handle(store, "b", "t t")
    == Error(ports.Refused(domain.Invalid("task_id")))
  assert handler.handle(store, "b", "t") == Error(fake.called)
}
