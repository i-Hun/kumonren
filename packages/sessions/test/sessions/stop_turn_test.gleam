//// Behaviour of the stop slice with a fake store. No database needed.

import gleam/list
import sessions/domain
import sessions/fake
import sessions/ports
import sessions/refusal
import sessions/stop_turn/handler

fn answered(
  reply: Result(domain.StopOutcome, ports.StoreError),
) -> Result(domain.StopOutcome, refusal.Refusal) {
  let stop = fn(request) {
    let assert #("s-1", "turn-1") = domain.stop_parts(request)
    reply
  }
  handler.handle(
    ports.TurnStore(..fake.turns(), stop:),
    handler.Command(session_id: "s-1", turn_id: "turn-1"),
  )
}

pub fn the_answer_of_the_store_is_returned_test() -> Nil {
  assert answered(Ok(domain.StopAsked)) == Ok(domain.StopAsked)
  assert answered(Ok(domain.StoppedNow)) == Ok(domain.StoppedNow)
}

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
  assert answered(Error(error)) == Error(expected)
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  let refused = fn(session_id, turn_id) {
    handler.handle(fake.turns(), handler.Command(session_id:, turn_id:))
  }
  assert refused("", "turn-1")
    == Error(refusal.Rejected(domain.InvalidSessionId))
  assert refused("s-1", "a b") == Error(refusal.Rejected(domain.InvalidTurnId))
}
