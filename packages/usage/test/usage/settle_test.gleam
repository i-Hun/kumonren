//// Behaviour of the settle slice with a fake store.

import usage/domain
import usage/fake
import usage/ports
import usage/settle/handler.{Command}

const command =
  Command(
    request_id: "r-1",
    model_actual: "model-1",
    input_tokens: 10,
    output_tokens: 20,
    cost_micro: 50,
    cached_input_tokens: 0,
    cache_write_tokens: 0,
  )

pub fn a_sent_request_is_settled_test() -> Nil {
  let store =
    fake.settle(fn(request_id, measured) {
      assert request_id == "r-1"
      assert domain.model_actual(measured) == "model-1"
      assert domain.input_tokens(measured) == 10
      assert domain.output_tokens(measured) == 20
      assert domain.cost_micro(measured) == 50
      Ok(domain.Apply)
    })
  assert handler.handle(store, command) == Ok(domain.Apply)
}

pub fn a_replay_is_reported_test() -> Nil {
  let store = fake.settle(fn(_, _) { Ok(domain.AlreadyDone) })
  assert handler.handle(store, command) == Ok(domain.AlreadyDone)
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  let refused = fn(change) {
    let assert Error(ports.Refused(domain.Invalid(field:))) =
      handler.handle(fake.unreachable(), change)
    field
  }
  assert refused(Command(..command, request_id: "")) == "request_id"
  assert refused(Command(..command, model_actual: "a b")) == "model_actual"
  assert refused(Command(..command, input_tokens: 0)) == "input_tokens"
  assert refused(Command(..command, output_tokens: -1)) == "output_tokens"
  assert refused(Command(..command, cost_micro: 0)) == "cost_micro"
}

pub fn store_errors_stay_typed_test() -> Nil {
  let failing = fn(error) { fake.settle(fn(_, _) { Error(error) }) }
  assert handler.handle(failing(ports.StoreUnavailable), command)
    == Error(ports.StoreUnavailable)
  assert handler.handle(failing(ports.StoreDefect(detail: "x")), command)
    == Error(ports.StoreDefect(detail: "x"))
  assert handler.handle(
      failing(ports.Refused(domain.SettledDifferently)),
      command,
    )
    == Error(ports.Refused(domain.SettledDifferently))
}
