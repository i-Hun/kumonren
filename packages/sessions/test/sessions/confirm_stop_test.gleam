//// Behaviour of the confirm slice with a fake store. No database needed.

import gleam/list
import sessions/confirm_stop/handler
import sessions/domain
import sessions/fake
import sessions/ports
import sessions/refusal

fn answered(
  reply: Result(domain.StopConfirmed, ports.StoreError),
) -> Result(domain.StopConfirmed, refusal.Refusal) {
  let confirm_stop = fn(request) {
    let assert #("turn-1", 7) = domain.confirm_parts(request)
    reply
  }
  handler.handle(
    ports.TurnStore(..fake.turns(), confirm_stop:),
    handler.Command(turn_id: "turn-1", claim_number: 7),
  )
}

pub fn the_answer_of_the_store_is_returned_test() -> Nil {
  assert answered(Ok(domain.StopConfirmed)) == Ok(domain.StopConfirmed)
  assert answered(Ok(domain.StopConfirmedBefore))
    == Ok(domain.StopConfirmedBefore)
}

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
  assert answered(Error(error)) == Error(expected)
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  let refused = fn(turn_id, claim_number) {
    handler.handle(fake.turns(), handler.Command(turn_id:, claim_number:))
  }
  assert refused("", 7) == Error(refusal.Rejected(domain.InvalidTurnId))
  assert refused("turn-1", 0)
    == Error(refusal.Rejected(domain.InvalidClaimNumber))
}
