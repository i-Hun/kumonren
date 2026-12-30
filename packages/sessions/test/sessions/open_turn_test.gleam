//// Validation and opening refusal mapping. No database needed.

import sessions
import sessions/domain
import sessions/open_turn/handler
import sessions/ports
import sessions/refusal
import sessions/support

const command =
  handler.Command(turn_id: "turn-1", session_id: "s-1", message_sequence: 1)

fn refused(command: handler.Command) -> domain.Invalid {
  let assert Error(refusal.Rejected(invalid)) =
    handler.handle(sessions.postgres_turns(support.offline()), command)
  invalid
}

pub fn unknown_message_is_refused_test() -> Nil {
  assert handler.store_refusal(ports.StoreRefused(domain.UnknownMessage))
    == refusal.UnknownMessage
}

pub fn reused_turn_id_is_refused_test() -> Nil {
  assert handler.store_refusal(ports.StoreRefused(domain.TurnIdReused))
    == refusal.TurnIdReused
}

pub fn store_errors_stay_typed_test() -> Nil {
  assert handler.store_refusal(ports.StoreUnavailable) == refusal.TryAgain
  assert handler.store_refusal(ports.StoreDefect("x"))
    == refusal.StoreDefect("x")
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
