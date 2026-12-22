//// Behaviour of the complete slice with a fake store. No database needed.

import gleam/string
import sessions/complete_turn/handler
import sessions/domain
import sessions/ports

fn store(
  complete: fn(domain.Complete) -> Result(domain.Completed, ports.StoreError),
) -> ports.TurnStore {
  ports.TurnStore(
    open: fn(_) { Error(ports.StoreDefect("unused")) },
    claim: fn(_) { Error(ports.StoreDefect("unused")) },
    renew: fn(_) { Error(ports.StoreDefect("unused")) },
    complete: complete,
    fail: fn(_) { Error(ports.StoreDefect("unused")) },
    read: fn(_) { Error(ports.StoreDefect("unused")) },
  )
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

fn refused(command) -> domain.Invalid {
  let assert Error(handler.Rejected(invalid)) =
    handler.handle(unreachable(), command)
  invalid
}

pub fn the_answer_is_completed_test() {
  let seen = fn(request) {
    let assert #("turn-1", 7, "the answer", "") = domain.complete_parts(request)
    Ok(domain.Completed)
  }
  assert handler.handle(store(seen), command) == Ok(domain.Completed)
}

pub fn a_repeated_answer_is_completed_before_test() {
  let before = fn(_) { Ok(domain.CompletedBefore) }
  assert handler.handle(store(before), command) == Ok(domain.CompletedBefore)
}

pub fn refusals_are_typed_test() {
  let refusing = fn(refusal) { fn(_) { Error(ports.StoreRefused(refusal)) } }
  assert handler.handle(store(refusing(domain.NotClaimed)), command)
    == Error(handler.NotClaimed)
  assert handler.handle(store(refusing(domain.ClaimLost)), command)
    == Error(handler.ClaimLost)
  assert handler.handle(store(refusing(domain.TurnFinished)), command)
    == Error(handler.TurnFinished)
  assert handler.handle(store(refusing(domain.UnknownTurn)), command)
    == Error(handler.UnknownTurn)
}

pub fn store_errors_stay_typed_test() {
  assert handler.handle(store(fn(_) { Error(ports.StoreUnavailable) }), command)
    == Error(handler.TryAgain)
  let defect = fn(_) { Error(ports.StoreDefect("x")) }
  assert handler.handle(store(defect), command)
    == Error(handler.StoreDefect("x"))
}

pub fn invalid_input_never_reaches_the_store_test() {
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
