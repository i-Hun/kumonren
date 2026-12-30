//// Validation before completion can reach the database.

import gleam/string
import sessions
import sessions/complete_turn/handler
import sessions/domain
import sessions/refusal
import sessions/support

const command =
  handler.Command(
    turn_id: "turn-1",
    claim_number: 7,
    answer: "the answer",
    private_draft: "",
  )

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
