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
  let exchanges = checked(prior.exchanges)
  let limit = context.input_tokens - tools_bytes
  let within = fn(input_tokens) {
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
  // The configured input already excludes the maximum output. Leave room
  // for another batch, the previous status line and the handoff as well.
  case
    models.cacheable(context.route)
    && context.model_profile == model_profile.Free
    && limit >= 4096
  {
    True ->
      case within(limit * 2 / 3) {
        Ok(history.Summarize(through:, ..)) as early if through > 0 -> early
        Ok(history.Ready(..)) as ready -> ready
        Ok(history.TooLarge(..)) | Ok(history.Summarize(..)) -> within(limit)
        Error(reason) -> Error(reason)
      }
    False -> model_profile.plan(context.model_profile, limit, within)
  }
}

pub fn checked(
  exchanges: List(#(Int, List(String), String)),
) -> List(#(Int, List(String), String)) {
  list.map(exchanges, fn(exchange) {
    let #(sequence, question, stored) = exchange
    // A comparison is itself structured content with checked citations.
    let text = case answer.personal(stored) {
      Ok(text) -> text
      Error(Nil) -> stored
    }
    #(sequence, question, text)
  })
}

pub fn result_bytes(context: Context) -> Int {
  model_profile.result_bytes(context.model_profile, context.input_tokens)
}

pub fn refusal(failure: storage.Failure) -> history.Refusal {
  case failure {
    storage.Unavailable -> history.TryAgain
    storage.Constraint(name:) -> history.Failed("constraint " <> name)
    storage.Defect(detail:) -> history.Failed(detail)
  }
}
