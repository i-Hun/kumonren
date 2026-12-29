//// Behaviour of the release slice with a fake store.

import usage/domain
import usage/fake
import usage/ports
import usage/release/handler.{Command}

const command = Command(request_id: "r-1")

pub fn a_reserved_request_is_released_test() -> Nil {
  let store =
    fake.release(fn(request_id) {
      assert request_id == "r-1"
      Ok(domain.Apply)
    })
  assert handler.handle(store, command) == Ok(domain.Apply)
}

pub fn a_replay_is_reported_test() -> Nil {
  let store = fake.release(fn(_) { Ok(domain.AlreadyDone) })
  assert handler.handle(store, command) == Ok(domain.AlreadyDone)
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  let assert Error(ports.Refused(domain.Invalid(field: "request_id"))) =
    handler.handle(fake.unreachable(), Command(request_id: "a b"))
  Nil
}

pub fn store_errors_stay_typed_test() -> Nil {
  let failing = fn(error) { fake.release(fn(_) { Error(error) }) }
  assert handler.handle(failing(ports.StoreUnavailable), command)
    == Error(ports.StoreUnavailable)
  assert handler.handle(failing(ports.StoreDefect(detail: "x")), command)
    == Error(ports.StoreDefect(detail: "x"))
  assert handler.handle(failing(ports.Refused(domain.AlreadySent)), command)
    == Error(ports.Refused(domain.AlreadySent))
}
