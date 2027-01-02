//// What the model reads about its own turn: how much of each limit is used.
//// It is the last message of a request and no part of the history, so it is
//// never stale and the provider can reuse all that stands before it.
////
//// The hub refuses a repeat of a request with another input. So the line leaves
//// out the clock and all attempts of the request that it is made for. A new
//// limit, or an old attempt settled by hand, between a send and its repeat
//// still changes the line, and that turn fails.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import history
import hub/context.{type Context}
import hub/context_retry
import hub/split_guard
import storage
import usage

/// More than the message of the line takes: its text, the JSON around it and
/// the room that the planner counts for a message.
const line_room = 512

/// The working copy with the line behind it. `allowance` says which turn this
/// one counts against and how much it may use. The first request of a turn has
/// nothing to report, and a copy that leaves no room for the line goes without.
pub fn add(
  context: Context,
  turn_id: String,
  allowance: split_guard.Allowance,
  prepared: history.Context,
  input_tokens: Int,
  round: Int,
) -> Result(history.Context, storage.Failure) {
  case prepared {
    history.Summarize(..) | history.TooLarge(..) -> Ok(prepared)
    history.Ready(tokens:, ..) if tokens + line_room > input_tokens ->
      Ok(prepared)
    history.Ready(messages:, tokens:) -> {
      use replies <- result.try(history.reply_count(context.database, turn_id))
      use <- bool.guard(replies == 0, Ok(prepared))
      let request =
        context_retry.id(
          turn_id <> "/model-" <> int.to_string(replies + 1),
          round,
        )
      use #(micro, requests) <- result.map(usage.turn_used(
        context.database,
        allowance.turn_id,
        request,
      ))
      let messages =
        with_line(allowance, messages, tokens, input_tokens, micro, requests)
      history.Ready(messages:, tokens: tokens + line_room)
    }
  }
}

/// Rebuild the transient message using only reservations that preceded
/// this request. Later summary attempts must not change it on restart.
pub fn previous(
  context: Context,
  allowance: split_guard.Allowance,
  request: String,
  number: Int,
  messages: List(history.Message),
  tokens: Int,
  input_tokens: Int,
) -> Result(List(history.Message), storage.Failure) {
  use <- bool.guard(
    number == 1 || tokens + line_room > input_tokens,
    Ok(messages),
  )
  use #(micro, requests) <- result.map(usage.before_request(
    context.database,
    allowance.turn_id,
    request,
  ))
  with_line(allowance, messages, tokens, input_tokens, micro, requests)
}

fn with_line(
  allowance: split_guard.Allowance,
  messages: List(history.Message),
  tokens: Int,
  input_tokens: Int,
  micro: Int,
  requests: Int,
) -> List(history.Message) {
  let line =
    text(
      requests:,
      request_limit: allowance.request_limit,
      cost: option.map(allowance.limit_micro, percent(micro, _)),
      context: percent(tokens, input_tokens),
    )
  list.append(messages, [history.User(line)])
}

fn text(
  requests requests: Int,
  request_limit request_limit: Int,
  cost cost: Option(Int),
  context context: Int,
) -> String {
  let #(cost, limits) = case cost {
    Some(cost) -> #(
      " Cost: " <> int.to_string(cost) <> "% of the turn limit.",
      "the requests or the cost reach",
    )
    None -> #("", "the requests reach")
  }
  "[status line of the system, not a message of the person] Model requests: "
  <> int.to_string(requests)
  <> " of "
  <> int.to_string(request_limit)
  <> " used."
  <> cost
  <> " Context: "
  <> int.to_string(context)
  <> "% full. When "
  <> limits
  <> " the limit, the turn ends without your answer."
}

/// Rounded up: a limit never looks further away than it is.
fn percent(part: Int, whole: Int) -> Int {
  { part * 100 + whole - 1 } / whole
}
