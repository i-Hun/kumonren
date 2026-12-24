//// Behaviour of the set_budget slice with a fake store.

import usage/domain
import usage/fake
import usage/ports
import usage/set_budget/handler.{Command}

const command = Command(account: "a-1", period: "2026-12", limit_micro: 500)

pub fn a_valid_budget_is_stored_test() -> Nil {
  let store =
    fake.set_budget(fn(account, period, limit_micro) {
      assert account == "a-1"
      assert period == "2026-12"
      assert limit_micro == 500
      Ok(Nil)
    })
  assert handler.handle(store, command) == Ok(Nil)
}

pub fn a_refused_limit_is_named_test() -> Nil {
  assert handler.handle(fake.unreachable(), Command(..command, limit_micro: -1))
    == Error(ports.Refused(domain.Invalid(field: "limit_micro")))
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  assert handler.handle(fake.unreachable(), Command(..command, account: ""))
    == Error(ports.Refused(domain.Invalid(field: "account")))
  assert handler.handle(fake.unreachable(), Command(..command, account: "a b"))
    == Error(ports.Refused(domain.Invalid(field: "account")))
  assert handler.handle(fake.unreachable(), Command(..command, period: ""))
    == Error(ports.Refused(domain.Invalid(field: "period")))
}

pub fn store_errors_stay_typed_test() -> Nil {
  let failing = fn(error) { fake.set_budget(fn(_, _, _) { Error(error) }) }
  assert handler.handle(failing(ports.StoreUnavailable), command)
    == Error(ports.StoreUnavailable)
  assert handler.handle(failing(ports.StoreDefect(detail: "x")), command)
    == Error(ports.StoreDefect(detail: "x"))
  assert handler.handle(failing(ports.Refused(domain.BudgetExhausted)), command)
    == Error(ports.Refused(domain.BudgetExhausted))
}
