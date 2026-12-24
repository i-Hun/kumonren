//// Behaviour of the open slice with a fake store. No database needed.

import sessions/domain
import sessions/fake
import sessions/open_turn/handler
import sessions/ports
import sessions/refusal

fn store(
  open: fn(domain.Open) -> Result(domain.Opened, ports.StoreError),
) -> ports.TurnStore {
  ports.TurnStore(..fake.turns(), open:)
}

fn unreachable() -> ports.TurnStore {
  store(fn(_) { Error(ports.StoreDefect("the store must not be called")) })
}

const command =
  handler.Command(turn_id: "turn-1", session_id: "s-1", message_sequence: 1)

fn refused(command: handler.Command) -> domain.Invalid {
  let assert Error(refusal.Rejected(invalid)) =
    handler.handle(unreachable(), command)
  invalid
}

pub fn new_turn_is_opened_for_the_message_test() -> Nil {
  let seen = fn(request) {
    let #(turn_id, _, _) = domain.open_parts(request)
    Ok(domain.Opened(turn_id))
  }
  assert handler.handle(store(seen), command) == Ok(domain.Opened("turn-1"))
}

pub fn already_open_returns_the_first_id_test() -> Nil {
  let replaying = fn(_) { Ok(domain.AlreadyOpen("first")) }
  assert handler.handle(store(replaying), command)
    == Ok(domain.AlreadyOpen("first"))
}

pub fn another_message_waits_while_the_session_is_busy_test() -> Nil {
  assert handler.handle(store(fn(_) { Ok(domain.Queued) }), command)
    == Ok(domain.Queued)
}

pub fn unknown_message_is_refused_test() -> Nil {
  let refusing = fn(_) { Error(ports.StoreRefused(domain.UnknownMessage)) }
  assert handler.handle(store(refusing), command)
    == Error(refusal.UnknownMessage)
}

pub fn reused_turn_id_is_refused_test() -> Nil {
  let refusing = fn(_) { Error(ports.StoreRefused(domain.TurnIdReused)) }
  assert handler.handle(store(refusing), command) == Error(refusal.TurnIdReused)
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
  assert refused(handler.Command(..command, turn_id: "a b"))
    == domain.InvalidTurnId
  assert refused(handler.Command(..command, session_id: ""))
    == domain.InvalidSessionId
  assert refused(handler.Command(..command, message_sequence: 0))
    == domain.InvalidSequence
  assert refused(handler.Command(..command, message_sequence: -1))
    == domain.InvalidSequence
}
