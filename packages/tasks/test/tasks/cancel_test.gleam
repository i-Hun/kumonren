import tasks/cancel/handler
import tasks/domain
import tasks/fake
import tasks/ports

pub fn bad_identifiers_never_reach_the_store_test() -> Nil {
  let store = fake.unreachable()
  assert handler.handle(store, "", "t")
    == Error(ports.Refused(domain.Invalid("board_id")))
  assert handler.handle(store, "b", "")
    == Error(ports.Refused(domain.Invalid("task_id")))
  assert handler.handle(store, "b", "t") == Error(fake.called)
}
