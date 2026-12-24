//// Behaviour of the close slice with a fake store. No database needed.

import gleam/option.{type Option, None, Some}
import sessions/close_stopped/handler
import sessions/domain
import sessions/fake
import sessions/ports

fn answered(
  reply: Result(Option(String), ports.StoreError),
) -> Result(Option(String), handler.Refusal) {
  handler.handle(ports.TurnStore(..fake.turns(), close_stopped: fn() { reply }))
}

pub fn the_closed_turn_is_named_test() -> Nil {
  assert answered(Ok(Some("turn-1"))) == Ok(Some("turn-1"))
  assert answered(Ok(None)) == Ok(None)
}

pub fn store_errors_stay_typed_test() -> Nil {
  assert answered(Error(ports.StoreUnavailable)) == Error(handler.TryAgain)
  assert answered(Error(ports.StoreDefect("x")))
    == Error(handler.StoreDefect("x"))
  assert answered(Error(ports.StoreRefused(domain.UnknownTurn)))
    == Error(handler.StoreDefect("unexpected refusal"))
}
