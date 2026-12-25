//// What the next model request of a turn holds: the earlier exchanges of the
//// conversation and the working copy of the turn, within the input limit.

import gleam/list
import gleam/result
import history
import hub/answer
import hub/context.{type Context}
import hub/model_profile
import models
import sessions
import storage

/// Plans for /context and paid summaries; under a claim lock both stores use `tx`.
pub fn plan(
  context: Context,
  turn_id: String,
  tools_bytes: Int,
) -> Result(history.Context, history.Refusal) {
  use prior <- result.try(
    sessions.prior_exchanges(context.db, turn_id)
    |> result.map_error(refusal),
  )
  let exchanges =
    list.map(prior.exchanges, fn(exchange) {
      let #(sequence, question, stored) = exchange
      // A comparison is itself structured content with checked citations.
      let text = case answer.personal(stored) {
        Ok(text) -> text
        Error(_) -> stored
      }
      #(sequence, question, text)
    })
  use input_tokens <- model_profile.plan(
    context.model_profile,
    context.input_tokens - tools_bytes,
  )
  history.prepare_context(
    context.history,
    turn_id:,
    summary: prior.summary,
    exchanges:,
    input_tokens:,
    result_bytes: result_bytes(context),
    image_tokens: models.image_tokens(context.route),
  )
}

/// The longest tool result that the model sees in full.
pub fn result_bytes(context: Context) -> Int {
  model_profile.result_bytes(context.model_profile, context.input_tokens)
}

/// A failure of the database in the words of the history.
pub fn refusal(failure: storage.Failure) -> history.Refusal {
  case failure {
    storage.Unavailable -> history.TryAgain
    storage.Constraint(name:) -> history.Failed("constraint " <> name)
    storage.Defect(detail:) -> history.Failed(detail)
  }
}
