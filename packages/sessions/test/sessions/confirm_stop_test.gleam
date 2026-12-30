//// Validation and confirmation refusal mapping. No database needed.

import gleam/list
import sessions
import sessions/confirm_stop/handler
import sessions/domain
import sessions/ports
import sessions/refusal
import sessions/support

pub fn refusals_are_typed_test() -> Nil {
  use #(error, expected) <- list.each([
    #(ports.StoreRefused(domain.UnknownTurn), refusal.UnknownTurn),
    #(ports.StoreRefused(domain.NotClaimed), refusal.NotClaimed),
    #(ports.StoreRefused(domain.ClaimLost), refusal.ClaimLost),
    #(ports.StoreRefused(domain.StopNotRequested), refusal.StopNotRequested),
    #(ports.StoreRefused(domain.TurnFinished), refusal.TurnFinished),
    #(
      ports.StoreRefused(domain.UnknownSession),
      refusal.StoreDefect("unexpected refusal"),
    ),
    #(ports.StoreUnavailable, refusal.TryAgain),
    #(ports.StoreDefect("x"), refusal.StoreDefect("x")),
  ])
  assert handler.store_refusal(error) == expected
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  let store = sessions.postgres_turns(support.offline())
  let refused = fn(turn_id, claim_number) {
    handler.handle(store, handler.Command(turn_id:, claim_number:))
  }
  assert refused("", 7) == Error(refusal.Rejected(domain.InvalidTurnId))
  assert refused("turn-1", 0)
    == Error(refusal.Rejected(domain.InvalidClaimNumber))
}
