import tasks/domain
import tasks/fake
import tasks/list/handler
import tasks/ports

pub fn a_bad_board_id_never_reaches_the_store_test() -> Nil {
  let store = fake.unreachable()
  assert handler.handle(store, "")
    == Error(ports.Refused(domain.Invalid("board_id")))
  assert handler.handle(store, "b b")
    == Error(ports.Refused(domain.Invalid("board_id")))
  assert handler.handle(store, "b") == Error(fake.called)
}
