//// Validation and stop refusal mapping. No database needed.

import gleam/list
import sessions
import sessions/domain
import sessions/ports
import sessions/refusal
import sessions/stop_turn/handler
import sessions/support

pub fn refusals_are_typed_test() -> Nil {
  use #(error, expected) <- list.each([
    #(ports.StoreRefused(domain.UnknownTurn), refusal.UnknownTurn),
    #(ports.StoreRefused(domain.TurnFinished), refusal.TurnFinished),
    #(
      ports.StoreRefused(domain.ClaimLost),
      refusal.StoreDefect("unexpected refusal"),
    ),
    #(ports.StoreUnavailable, refusal.TryAgain),
    #(ports.StoreDefect("x"), refusal.StoreDefect("x")),
  ])
  assert handler.store_refusal(error) == expected
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  let store = sessions.postgres_turns(support.offline())
  let refused = fn(session_id, turn_id) {
    handler.handle(store, handler.Command(session_id:, turn_id:))
  }
  assert refused("", "turn-1")
    == Error(refusal.Rejected(domain.InvalidSessionId))
  assert refused("s-1", "a b") == Error(refusal.Rejected(domain.InvalidTurnId))
}
