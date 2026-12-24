//// Behaviour of the complete slice with a fake store. No database needed.

import gleam/string
import sessions/complete_turn/handler
import sessions/domain
import sessions/fake
import sessions/ports
import sessions/refusal

fn store(
  complete: fn(domain.Complete) -> Result(domain.Completed, ports.StoreError),
) -> ports.TurnStore {
  ports.TurnStore(..fake.turns(), complete:)
}

fn unreachable() -> ports.TurnStore {
  store(fn(_) { Error(ports.StoreDefect("the store must not be called")) })
}

const command =
  handler.Command(
    turn_id: "turn-1",
    claim_number: 7,
    answer: "the answer",
    private_draft: "",
  )

fn refused(command: handler.Command) -> domain.Invalid {
  let assert Error(refusal.Rejected(invalid)) =
    handler.handle(unreachable(), command)
  invalid
}

pub fn the_answer_is_completed_test() -> Nil {
  let seen = fn(request) {
    let assert #("turn-1", 7, "the answer", "") = domain.complete_parts(request)
    Ok(domain.Completed)
  }
  assert handler.handle(store(seen), command) == Ok(domain.Completed)
}

pub fn a_repeated_answer_is_completed_before_test() -> Nil {
  let before = fn(_) { Ok(domain.CompletedBefore) }
  assert handler.handle(store(before), command) == Ok(domain.CompletedBefore)
}

pub fn refusals_are_typed_test() -> Nil {
  let refusing = fn(refusal) { fn(_) { Error(ports.StoreRefused(refusal)) } }
  assert handler.handle(store(refusing(domain.NotClaimed)), command)
    == Error(refusal.NotClaimed)
  assert handler.handle(store(refusing(domain.ClaimLost)), command)
    == Error(refusal.ClaimLost)
  assert handler.handle(store(refusing(domain.TurnFinished)), command)
    == Error(refusal.TurnFinished)
  assert handler.handle(store(refusing(domain.TurnStopped)), command)
    == Error(refusal.TurnStopped)
  assert handler.handle(store(refusing(domain.UnknownTurn)), command)
    == Error(refusal.UnknownTurn)
}

pub fn store_errors_stay_typed_test() -> Nil {
  assert handler.handle(store(fn(_) { Error(ports.StoreUnavailable) }), command)
    == Error(refusal.TryAgain)
  let defect = fn(_) { Error(ports.StoreDefect("x")) }
  assert handler.handle(store(defect), command)
    == Error(refusal.StoreDefect("x"))
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  assert refused(handler.Command(..command, turn_id: ""))
    == domain.InvalidTurnId
  assert refused(handler.Command(..command, claim_number: 0))
    == domain.InvalidClaimNumber
  assert refused(handler.Command(..command, answer: "")) == domain.EmptyAnswer
  assert refused(handler.Command(..command, answer: "  \n "))
    == domain.EmptyAnswer
  assert refused(handler.Command(..command, answer: "a\u{0000}b"))
    == domain.NullCharacter
  assert refused(handler.Command(..command, private_draft: "\u{0000}"))
    == domain.NullCharacter
  let long = string.repeat("a", domain.answer_limit + 1)
  assert refused(handler.Command(..command, answer: long))
    == domain.TextTooLong(domain.answer_limit)
  assert refused(handler.Command(..command, private_draft: long))
    == domain.TextTooLong(domain.answer_limit)
}
