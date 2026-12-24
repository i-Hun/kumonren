import tasks/change_link/handler
import tasks/domain.{Add, Link, Remove}
import tasks/fake
import tasks/ports

pub fn a_bad_link_never_reaches_the_store_test() -> Nil {
  let store = fake.unreachable()
  assert handler.handle(store, Link("", "p", "c"), Add)
    == Error(ports.Refused(domain.Invalid("board_id")))
  assert handler.handle(store, Link("b", "", "c"), Add)
    == Error(ports.Refused(domain.Invalid("parent_id")))
  assert handler.handle(store, Link("b", "p", ""), Remove)
    == Error(ports.Refused(domain.Invalid("child_id")))
  assert handler.handle(store, Link("b", "a", "a"), Add)
    == Error(ports.Refused(domain.Cycle))
  assert handler.handle(store, Link("b", "p", "c"), Add) == Error(fake.called)
}
