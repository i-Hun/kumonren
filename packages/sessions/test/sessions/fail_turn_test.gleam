//// Behaviour of the fail slice with a fake store. No database needed.

import gleam/string
import sessions/domain
import sessions/fail_turn/handler
import sessions/ports

fn store(
  fail: fn(domain.Fail) -> Result(domain.Failed, ports.StoreError),
) -> ports.TurnStore {
  ports.TurnStore(
    open: fn(_) { Error(ports.StoreDefect("unused")) },
    claim: fn(_) { Error(ports.StoreDefect("unused")) },
    renew: fn(_) { Error(ports.StoreDefect("unused")) },
    complete: fn(_) { Error(ports.StoreDefect("unused")) },
    fail: fail,
    read: fn(_) { Error(ports.StoreDefect("unused")) },
  )
}

fn unreachable() -> ports.TurnStore {
  store(fn(_) { Error(ports.StoreDefect("the store must not be called")) })
}

const command =
  handler.Command(turn_id: "turn-1", claim_number: 7, code: "engine_crashed")

fn refused(command) -> domain.Invalid {
  let assert Error(handler.Rejected(invalid)) =
    handler.handle(unreachable(), command)
  invalid
}

pub fn a_running_turn_is_failed_test() {
  let seen = fn(request) {
    let assert #("turn-1", 7, "engine_crashed") = domain.fail_parts(request)
    Ok(domain.TurnFailed)
  }
  assert handler.handle(store(seen), command) == Ok(domain.TurnFailed)
}

pub fn a_repeated_code_was_failed_before_test() {
  let before = fn(_) { Ok(domain.TurnFailedBefore) }
  assert handler.handle(store(before), command) == Ok(domain.TurnFailedBefore)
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
  assert refused(handler.Command(..command, code: "")) == domain.InvalidCode
  assert refused(handler.Command(..command, code: "Has Space"))
    == domain.InvalidCode
  assert refused(handler.Command(..command, code: "Upper"))
    == domain.InvalidCode
  assert refused(handler.Command(..command, code: "a_b-c"))
    == domain.InvalidCode
  let long = string.repeat("a", 65)
  assert refused(handler.Command(..command, code: long)) == domain.InvalidCode
}
