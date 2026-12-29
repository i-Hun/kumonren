//// Behaviour of the mark_sent slice with a fake store.

import usage/domain
import usage/fake
import usage/mark_sent/handler.{Command}
import usage/ports

const command = Command(request_id: "r-1")

pub fn a_reserved_request_is_marked_test() -> Nil {
  let store =
    fake.mark_sent(fn(request_id) {
      assert request_id == "r-1"
      Ok(Nil)
    })
  assert handler.handle(store, command) == Ok(Nil)
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  let assert Error(ports.Refused(domain.Invalid(field: "request_id"))) =
    handler.handle(fake.unreachable(), Command(request_id: ""))
  Nil
}

pub fn store_errors_stay_typed_test() -> Nil {
  let failing = fn(error) { fake.mark_sent(fn(_) { Error(error) }) }
  assert handler.handle(failing(ports.StoreUnavailable), command)
    == Error(ports.StoreUnavailable)
  assert handler.handle(failing(ports.StoreDefect(detail: "x")), command)
    == Error(ports.StoreDefect(detail: "x"))
  assert handler.handle(failing(ports.Refused(domain.AlreadySent)), command)
    == Error(ports.Refused(domain.AlreadySent))
}
