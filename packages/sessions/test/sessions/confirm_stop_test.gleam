//// Behaviour of the confirm slice with a fake store. No database needed.

import gleam/list
import sessions/confirm_stop/handler
import sessions/domain
import sessions/fake
import sessions/ports

fn answered(
  reply: Result(domain.StopConfirmed, ports.StoreError),
) -> Result(domain.StopConfirmed, handler.Refusal) {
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
  use #(error, refusal) <- list.each([
    #(ports.StoreRefused(domain.UnknownTurn), handler.UnknownTurn),
    #(ports.StoreRefused(domain.NotClaimed), handler.NotClaimed),
    #(ports.StoreRefused(domain.ClaimLost), handler.ClaimLost),
    #(ports.StoreRefused(domain.StopNotRequested), handler.StopNotRequested),
    #(ports.StoreRefused(domain.TurnFinished), handler.TurnFinished),
    #(
      ports.StoreRefused(domain.UnknownSession),
      handler.StoreDefect("unexpected refusal"),
    ),
    #(ports.StoreUnavailable, handler.TryAgain),
    #(ports.StoreDefect("x"), handler.StoreDefect("x")),
  ])
  assert answered(Error(error)) == Error(refusal)
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  let refused = fn(turn_id, claim_number) {
    handler.handle(fake.turns(), handler.Command(turn_id:, claim_number:))
  }
  assert refused("", 7) == Error(handler.Rejected(domain.InvalidTurnId))
  assert refused("turn-1", 0)
    == Error(handler.Rejected(domain.InvalidClaimNumber))
}
