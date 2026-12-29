import tasks/domain
import tasks/fake
import tasks/list/handler
import tasks/ports

pub fn a_bad_board_id_never_reaches_the_store_test() -> Nil {
  let store = fake.unreachable()
  assert handler.handle(store, "", full: True)
    == Error(ports.Refused(domain.Invalid("board_id")))
  assert handler.handle(store, "b b", full: False)
    == Error(ports.Refused(domain.Invalid("board_id")))
  assert handler.handle(store, "b", full: True) == Error(fake.called)
}
