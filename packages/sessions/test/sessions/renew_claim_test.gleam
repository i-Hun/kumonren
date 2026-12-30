//// Validation and the refusal mapping shared by renewal, completion and failure.

import gleam/list
import sessions
import sessions/domain
import sessions/ports
import sessions/refusal
import sessions/renew_claim/handler
import sessions/support

const command =
  handler.Command(turn_id: "turn-1", claim_number: 7, lease_seconds: 60)

fn refused(command: handler.Command) -> domain.Invalid {
  let assert Error(refusal.Rejected(invalid)) =
    handler.handle(sessions.postgres_turns(support.offline()), command)
  invalid
}

pub fn refusals_are_typed_test() -> Nil {
  use #(reason, expected) <- list.each([
    #(domain.UnknownTurn, refusal.UnknownTurn),
    #(domain.NotClaimed, refusal.NotClaimed),
    #(domain.ClaimLost, refusal.ClaimLost),
    #(domain.TurnFinished, refusal.TurnFinished),
    #(domain.TurnStopped, refusal.TurnStopped),
  ])
  assert refusal.claimed_turn(ports.StoreRefused(reason)) == expected
}

pub fn store_errors_stay_typed_test() -> Nil {
  assert refusal.claimed_turn(ports.StoreUnavailable) == refusal.TryAgain
  assert refusal.claimed_turn(ports.StoreDefect("x"))
    == refusal.StoreDefect("x")
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  assert refused(handler.Command(..command, turn_id: ""))
    == domain.InvalidTurnId
  assert refused(handler.Command(..command, claim_number: 0))
    == domain.InvalidClaimNumber
  assert refused(handler.Command(..command, lease_seconds: 0))
    == domain.InvalidLease
  assert refused(handler.Command(..command, lease_seconds: 3601))
    == domain.InvalidLease
}
