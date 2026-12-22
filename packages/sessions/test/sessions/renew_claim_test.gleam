//// Behaviour of the renew slice with a fake store. No database needed.

import gleam/list
import sessions/domain
import sessions/ports
import sessions/renew_claim/handler

fn store(
  renew: fn(domain.Renew) -> Result(Nil, ports.StoreError),
) -> ports.TurnStore {
  ports.TurnStore(
    open: fn(_) { Error(ports.StoreDefect("unused")) },
    claim: fn(_) { Error(ports.StoreDefect("unused")) },
    renew: renew,
    complete: fn(_) { Error(ports.StoreDefect("unused")) },
    fail: fn(_) { Error(ports.StoreDefect("unused")) },
    read: fn(_) { Error(ports.StoreDefect("unused")) },
  )
}

const command =
  handler.Command(turn_id: "turn-1", claim_number: 7, lease_seconds: 60)

fn answered(error: ports.StoreError) -> Result(Nil, handler.Refusal) {
  handler.handle(store(fn(_) { Error(error) }), command)
}

fn refused(command) -> domain.Invalid {
  let unreachable =
    store(fn(_) { Error(ports.StoreDefect("the store must not be called")) })
  let assert Error(handler.Rejected(invalid)) =
    handler.handle(unreachable, command)
  invalid
}

pub fn the_claim_is_renewed_test() {
  let seen = fn(request) {
    let assert #("turn-1", 7, 60) = domain.renew_parts(request)
    Ok(Nil)
  }
  assert handler.handle(store(seen), command) == Ok(Nil)
}

pub fn refusals_are_typed_test() {
  use #(refusal, expected) <- list.each([
    #(domain.UnknownTurn, handler.UnknownTurn),
    #(domain.NotClaimed, handler.NotClaimed),
    #(domain.ClaimLost, handler.ClaimLost),
    #(domain.TurnFinished, handler.TurnFinished),
  ])
  assert answered(ports.StoreRefused(refusal)) == Error(expected)
}

pub fn store_errors_stay_typed_test() {
  assert answered(ports.StoreUnavailable) == Error(handler.TryAgain)
  assert answered(ports.StoreDefect("x")) == Error(handler.StoreDefect("x"))
}

pub fn invalid_input_never_reaches_the_store_test() {
  assert refused(handler.Command(..command, turn_id: ""))
    == domain.InvalidTurnId
  assert refused(handler.Command(..command, claim_number: 0))
    == domain.InvalidClaimNumber
  assert refused(handler.Command(..command, lease_seconds: 0))
    == domain.InvalidLease
  assert refused(handler.Command(..command, lease_seconds: 3601))
    == domain.InvalidLease
}
