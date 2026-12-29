//// Behaviour of the reserve slice with a fake store.

import usage/domain
import usage/fake
import usage/ports
import usage/reserve/handler.{type Command, Command}

fn command() -> Command {
  Command(
    request_id: "r-1",
    turn_id: "t-1",
    account: "a-1",
    period: "2026-12",
    route: "chat",
    request_digest: "sha256:abc",
    price_version: "v1",
    maximum_micro: 100,
    turn_limit_micro: 1000,
    turn_request_limit: 3,
    shares: [],
  )
}

pub fn a_valid_request_is_reserved_test() -> Nil {
  let store =
    fake.reserve(fn(request) {
      assert domain.request_id(request) == "r-1"
      assert domain.turn_id(request) == "t-1"
      assert domain.maximum_micro(request) == 100
      assert domain.turn_limit_micro(request) == 1000
      assert domain.turn_request_limit(request) == 3
      Ok(domain.Apply)
    })
  assert handler.handle(store, command()) == Ok(domain.Apply)
}

pub fn a_replay_is_reported_test() -> Nil {
  let store = fake.reserve(fn(_) { Ok(domain.AlreadyDone) })
  assert handler.handle(store, command()) == Ok(domain.AlreadyDone)
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  let base = command()
  let refused = fn(change) {
    let assert Error(ports.Refused(domain.Invalid(field:))) =
      handler.handle(fake.unreachable(), change)
    field
  }
  assert refused(Command(..base, request_id: "")) == "request_id"
  assert refused(Command(..base, turn_id: "a b")) == "turn_id"
  assert refused(Command(..base, account: "ж")) == "account"
  assert refused(Command(..base, period: "")) == "period"
  assert refused(Command(..base, route: "a/b c")) == "route"
  assert refused(Command(..base, request_digest: "")) == "request_digest"
  assert refused(Command(..base, price_version: "")) == "price_version"
  assert refused(Command(..base, maximum_micro: 0)) == "maximum_micro"
  assert refused(Command(..base, maximum_micro: domain.max_micro + 1))
    == "maximum_micro"
  assert refused(Command(..base, turn_limit_micro: -1)) == "turn_limit_micro"
  assert refused(Command(..base, turn_request_limit: 0)) == "turn_request_limit"
}

pub fn store_errors_stay_typed_test() -> Nil {
  let failing = fn(error) { fake.reserve(fn(_) { Error(error) }) }
  assert handler.handle(failing(ports.StoreUnavailable), command())
    == Error(ports.StoreUnavailable)
  assert handler.handle(failing(ports.StoreDefect(detail: "x")), command())
    == Error(ports.StoreDefect(detail: "x"))
  assert handler.handle(
      failing(ports.Refused(domain.BudgetExhausted)),
      command(),
    )
    == Error(ports.Refused(domain.BudgetExhausted))
}
