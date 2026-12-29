//// Behaviour of the set_limit slice with a fake store.

import gleam/option.{None, Some}
import usage/domain
import usage/fake
import usage/ports
import usage/set_limit/handler.{Command}

const command =
  Command(account: "person/ann", period: "all", limit_micro: Some(500))

pub fn a_limit_is_stored_or_removed_test() -> Nil {
  let store =
    fake.set_limit(fn(account, period, limit_micro) {
      assert account == "person/ann"
      assert period == "all"
      assert limit_micro == Some(500) || limit_micro == None
      Ok(Nil)
    })
  assert handler.handle(store, command) == Ok(Nil)
  assert handler.handle(store, Command(..command, limit_micro: None)) == Ok(Nil)
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  let refused = fn(change, field) {
    assert handler.handle(fake.unreachable(), change)
      == Error(ports.Refused(domain.Invalid(field:)))
  }
  refused(Command(..command, account: "a b"), "account")
  refused(Command(..command, period: ""), "period")
  refused(Command(..command, limit_micro: Some(-1)), "limit_micro")
}

pub fn store_errors_stay_typed_test() -> Nil {
  let store = fake.set_limit(fn(_, _, _) { Error(ports.StoreUnavailable) })
  assert handler.handle(store, command) == Error(ports.StoreUnavailable)
}
