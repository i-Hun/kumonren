import gleam/option
import tasks/answer/handler
import tasks/domain.{Attempt}
import tasks/fake
import tasks/ports

pub fn bad_identifiers_never_reach_the_store_test() {
  let store = fake.unreachable()
  assert handler.handle(
      store,
      Attempt("b", "", 1),
      domain.Accepted,
      option.None,
    )
    == Error(ports.Refused(domain.Invalid("task_id")))
  assert handler.handle(
      store,
      Attempt("b", "t", 1),
      domain.Accepted,
      option.None,
    )
    == Error(fake.called)
}
