//// A session summary is a paid request whose input and output belong to the
//// hub. The engine can name a cut, but cannot supply messages, tools or text.

import gleam/bool
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import history
import hub/compaction
import hub/context.{type Context, Context}
import hub/context_plan
import hub/context_retry
import hub/history_api.{type NotRecorded, ClaimRefused, EventRefused}
import hub/reply
import identity
import model_routes
import models
import pog
import session_rewind
import sessions
import storage
import usage_requests
import wisp.{type Response}

type Request {
  Request(
    key: String,
    tools_bytes: Int,
    grant: identity.Grant,
    billed: String,
    target: compaction.Target,
  )
}

type Plan {
  Saved(text: String)
  /// This request ended before without a summary, and the plan goes on
  /// without it: the reply that said so was lost.
  Dropped
  Pay(through: Int, input: String, bytes: Int)
}

/// `ask` sends the paid request. It runs without a lock, so the plan is checked
/// again before the summary is saved. It gives a refusal that no repeat can
/// change to its second argument.
pub fn run(
  context: Context,
  target: compaction.Target,
  grant: identity.Grant,
  key: String,
  tools_bytes: Int,
  billed: String,
  ask: fn(String, fn(Response) -> Response, fn(String) -> Response) -> Response,
) -> Response {
  let request = Request(key:, tools_bytes:, grant:, billed:, target:)
  let ready = fn(plan) {
    case plan {
      Saved(text) -> receipt(text)
      Dropped -> dropped()
      Pay(through, input, bytes) -> {
        use output <- ask(input, drop(context, request, _))
        use text <- or_dropped(context, request, content(output, bytes))
        use transaction, _ <- history_api.with_claim(context, grant, receipt)
        // A journal write, Stop or another summary can win during the call.
        use current <- result.try(prepare(transaction, context, request))
        case current {
          Saved(saved) if saved == text -> Ok(saved)
          Saved(_) -> Error(EventRefused(history.RequestKeyReused))
          Dropped -> Error(EventRefused(history.UnsafeCut))
          Pay(..) if current == plan ->
            sessions.save_summary(
              transaction,
              grant.turn_id,
              key,
              0 - through,
              text,
            )
            |> result.map_error(ClaimRefused)
            |> result.replace(text)
          Pay(..) -> Error(EventRefused(history.UnsafeCut))
        }
      }
    }
  }
  // The callback runs after the claim transaction has committed.
  use transaction, _ <- history_api.with_claim(context, grant, ready)
  let unsafe = Error(EventRefused(history.UnsafeCut))
  let planned = prepare(transaction, context, request)
  use <- bool.guard(planned != unsafe, planned)
  use before <- result.try(
    usage_requests.recorded(transaction, grant.turn_id <> "/" <> key)
    |> result.map_error(unavailable),
  )
  case before {
    True -> Ok(Dropped)
    False -> unsafe
  }
}

fn unavailable(failure: storage.Failure) -> NotRecorded {
  EventRefused(context_plan.refusal(failure))
}

fn dropped() -> Response {
  reply.problem("summary_dropped", 409)
}

fn receipt(text: String) -> Response {
  reply.ok([#("summary", json.string(text))], 200)
}

fn prepare(
  transaction: pog.Connection,
  context: Context,
  request: Request,
) -> Result(Plan, NotRecorded) {
  let Request(key:, tools_bytes:, grant:, target:, ..) = request
  let turn_id = grant.turn_id
  use saved <- result.try(history_api.summary_receipt(transaction, turn_id, key))
  case saved {
    Some(#(cut, text)) ->
      case key == key_of(0 - cut, tools_bytes) {
        True -> Ok(Saved(text))
        False -> Error(EventRefused(history.RequestKeyReused))
      }
    None -> {
      use #(plan, retry) <- result.try(plan(transaction, context, request))
      use <- bool.guard(
        retry.stage == context_retry.Reserved
          || retry.stage == context_retry.Exhausted,
        Error(EventRefused(history.UnsafeCut)),
      )
      case plan {
        history.Summarize(through, source, tokens, bytes) if through < 0 -> {
          use <- bool.guard(
            key != key_of(through, tools_bytes),
            Error(EventRefused(history.UnsafeCut)),
          )
          let tokens = case target.summary_input {
            None -> tokens
            Some(_) -> int.min(tokens, models.max_output_tokens(target.route))
          }
          use input <- result.map(model_input(source, tokens))
          Pay(through, input, bytes)
        }
        history.Summarize(..) | history.Ready(..) | history.TooLarge(..) ->
          Error(EventRefused(history.UnsafeCut))
      }
    }
  }
}

fn plan(
  transaction: pog.Connection,
  context: Context,
  request: Request,
) -> Result(#(history.Context, context_retry.State), NotRecorded) {
  let locked =
    Context(
      ..context,
      database: transaction,
      history: history.postgres(transaction),
    )
  use #(plan, _, retry) <- result.map(
    context_plan.plan_with_limit(
      locked,
      request.grant.turn_id,
      request.tools_bytes,
      request.billed,
      request.target.summary_input,
    )
    |> result.map_error(EventRefused),
  )
  #(plan, retry)
}

fn model_input(
  source: List(history.Message),
  tokens: Int,
) -> Result(String, NotRecorded) {
  let instruction =
    history.User(
      "Retell the exchanges above: facts, instructions, numbers, sources, decisions, open steps. "
      <> "Keep each restriction of the person word for word. "
      <> "Plain text, at most "
      <> int.to_string(tokens)
      <> " tokens. Call no tool.",
    )
  use messages <- result.map(
    list.try_map(list.append(source, [instruction]), fn(message) {
      case message {
        history.User(text) -> Ok(line("user", text))
        history.ModelReply(text, "", []) -> Ok(line("assistant", text))
        history.ModelReply(..) | history.System(_) | history.ToolResult(..) ->
          Error(EventRefused(history.UnsafeCut))
      }
    }),
  )
  json.object([#("messages", json.preprocessed_array(messages))])
  |> json.to_string
}

fn line(role: String, content: String) -> json.Json {
  json.object([#("role", json.string(role)), #("content", json.string(content))])
}

fn or_dropped(
  context: Context,
  request: Request,
  found: Result(String, Unusable),
  next: fn(String) -> Response,
) -> Response {
  case found {
    Ok(text) -> next(text)
    Error(why) -> {
      let code = case why {
        EmptySummary -> "empty_summary"
        NullCharacter -> "null_character"
        InvalidReply -> "invalid_reply"
      }
      wisp.log_warning("a session summary was unusable: " <> code)
      drop(context, request, reply.problem(code, 422))
    }
  }
}

/// A person's request to summarise is a help, not a condition of the answer:
/// a summary that cannot be made ends the request, and the turn plans again
/// without it. `failed` stands when the context needs this summary anyway, and
/// when the turn has stopped or changed hands.
fn drop(context: Context, request: Request, failed: Response) -> Response {
  let Request(key:, tools_bytes:, grant:, ..) = request
  let outcome = {
    use transaction <- storage.transaction(
      context.database,
      on_failure: unavailable,
    )
    use _ <- result.try(
      sessions.hold_claim(
        transaction,
        session_id: grant.session_id,
        turn_id: grant.turn_id,
        claim_number: grant.claim_number,
        lease_seconds: context.claim_seconds,
      )
      |> result.map_error(ClaimRefused),
    )
    use _ <- result.try(
      session_rewind.drop_compaction(transaction, session_id: grant.session_id)
      |> result.map_error(ClaimRefused),
    )
    use #(plan, _) <- result.try(plan(transaction, context, request))
    let needed = case plan {
      history.Summarize(through:, ..) -> key == key_of(through, tools_bytes)
      history.TooLarge(..) -> True
      history.Ready(..) -> False
    }
    // The refusal rolls the request back.
    use <- bool.guard(needed, Error(EventRefused(history.UnsafeCut)))
    // The waits of the summary are not those of the answer.
    model_routes.unpark(transaction, grant.turn_id)
    |> result.map_error(unavailable)
  }
  case outcome {
    Ok(Nil) -> {
      wisp.log_warning("a requested summary could not be made")
      dropped()
    }
    Error(EventRefused(refusal)) ->
      case refusal == history.UnsafeCut {
        True -> failed
        False -> history_api.refuse(refusal)
      }
    Error(ClaimRefused(refusal)) ->
      case refusal == sessions.TryAgain {
        True -> reply.refuse(refusal)
        False -> failed
      }
  }
}

fn key_of(through: Int, tools_bytes: Int) -> String {
  "summary-" <> int.to_string(through) <> "-" <> int.to_string(tools_bytes)
}

/// Why an answer holds no summary.
pub type Unusable {
  EmptySummary
  NullCharacter
  /// Calls of tools, a text that was cut, or no answer of ours at all.
  InvalidReply
}

/// The summary in a model's answer, or why it holds none.
pub fn content(output: String, bytes: Int) -> Result(String, Unusable) {
  let decoder = {
    use text <- decode.field("content", decode.string)
    use calls <- decode.field("tool_calls", decode.list(decode.dynamic))
    use cut <- decode.optional_field("cut", False, decode.bool)
    decode.success(#(text, calls, cut))
  }
  case json.parse(output, decoder) {
    Ok(#(text, [], False)) -> {
      let summary = fit(text, bytes)
      use <- bool.guard(string.trim(summary) == "", Error(EmptySummary))
      use <- bool.guard(
        string.contains(summary, "\u{0000}"),
        Error(NullCharacter),
      )
      Ok(summary)
    }
    _ -> Error(InvalidReply)
  }
}

/// For a replay: this send left a receipt, or no answer that could be one. In
/// the second case the turn went on without the summary.
pub fn accounted(
  database: pog.Connection,
  turn_id: String,
  base: String,
  id: String,
) -> Bool {
  let key = string.drop_start(base, string.length(turn_id) + 1)
  case
    sessions.find_summary(database, turn_id, key),
    models.postgres(database).find(id)
  {
    Error(_), _ | _, Error(_) -> False
    Ok(Some(_)), Ok(_) | Ok(None), Ok(None) -> True
    Ok(None), Ok(Some(answer)) ->
      models.overflow_bytes(answer) != None
      || answer.input_tokens < 1
      || answer.output_tokens < 1
      || result.is_error(content(answer.output, history.summary_bytes_limit))
  }
}

pub fn fit(text: String, bytes: Int) -> String {
  case history.escaped_bytes(text) <= bytes {
    True -> text
    False -> prefix(text, bytes, [])
  }
}

/// Only the escaped content counts against the planner's limit.
fn prefix(text: String, left: Int, kept: List(String)) -> String {
  case string.pop_grapheme(text) {
    Error(Nil) -> string.concat(list.reverse(kept))
    Ok(#(first, rest)) -> {
      let remaining = left - history.escaped_bytes(first)
      case remaining < 0 {
        True -> string.concat(list.reverse(kept))
        False -> prefix(rest, remaining, [first, ..kept])
      }
    }
  }
}
