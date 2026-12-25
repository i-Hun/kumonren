//// What the next model request of a turn holds: the earlier exchanges of the
//// conversation and the working copy of the turn, within the input limit.

import gleam/bool
import gleam/int
import gleam/list
import gleam/result
import gleam/string
import history
import hub/answer
import hub/context.{type Context}
import hub/model_profile
import models
import pog
import sessions
import storage
import usage

/// `billed` is the turn whose limits the requests of `turn` count against.
/// A correction changes the input of a reserved reply or an unpublished
/// checkpoint. The caller holds the claim while it reads both journals.
pub fn pinned(
  tx: pog.Connection,
  billed: String,
  turn: String,
) -> Result(Bool, storage.Failure) {
  use count <- result.try(history.reply_count(tx, turn))
  let next = turn <> "/model-" <> int.to_string(count + 1)
  use attempts <- result.try(usage.attempts(tx, billed, turn))
  use <- bool.guard(
    list.any(attempts, fn(attempt) { attempt.request_id == next }),
    Ok(True),
  )
  use saved <- result.try(models.has_answer(tx, next))
  use <- bool.guard(saved, Ok(True))
  // Cuts advance strictly. Both paths publish under the same summary key;
  // retries have a slash suffix and always have a base reservation.
  let cut =
    list.fold(attempts, 0, fn(latest, attempt) {
      case string.split_once(attempt.request_id, "/") {
        Ok(#(_, "handoff-" <> suffix)) | Ok(#(_, "summary-" <> suffix)) ->
          case int.parse(suffix) {
            Ok(number) -> int.max(latest, number)
            Error(Nil) -> latest
          }
        _ -> latest
      }
    })
  use <- bool.guard(cut == 0, Ok(False))
  use published <- result.map(history.has_batch(
    tx,
    turn,
    "summary-" <> int.to_string(cut),
  ))
  !published
}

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
      said: prior.said,
      exchanges:,
      input_tokens:,
      full_tokens: limit,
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
      Error(_) -> stored
    }
    #(sequence, question, text)
  })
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
