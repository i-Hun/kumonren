//// Validation before failure can reach the database.

import gleam/string
import sessions
import sessions/domain
import sessions/fail_turn/handler
import sessions/refusal
import sessions/support

const command =
  handler.Command(turn_id: "turn-1", claim_number: 7, code: "engine_crashed")

fn refused(command: handler.Command) -> domain.Invalid {
  let assert Error(refusal.Rejected(invalid)) =
    handler.handle(sessions.postgres_turns(support.offline()), command)
  invalid
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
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
