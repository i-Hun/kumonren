//// `message_intake.accept` for the models that an installation has now.

import gleam/option.{None}
import hub/message_intake.{type Choice, Choice}
import pog
import sessions

/// A message without a choice goes to the model of the operator.
pub const unchosen = Choice(message_intake.Operator, None, None)

/// `accept` for an installation with these models.
pub fn accepting(
  database: pog.Connection,
  operator: String,
  available: List(String),
) -> fn(String, String, String, String, Choice) ->
  Result(sessions.Receipt, sessions.Refusal) {
  fn(id, key, text, sandbox, choice) {
    message_intake.accept(
      database,
      operator,
      available,
      id,
      key,
      text,
      sandbox,
      choice,
    )
  }
}
