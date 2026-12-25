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
import hub/context.{type Context, Context}
import hub/context_plan
import hub/history_api.{type NotRecorded, ClaimRefused, EventRefused}
import hub/reply
import identity
import pog
import sessions
import wisp.{type Response}

type Request {
  Request(key: String, tools_bytes: Int, grant: identity.Grant)
}

type Plan {
  Saved(text: String)
  Pay(through: Int, input: String, bytes: Int)
}

/// `ask` sends the paid request. It runs without a lock, so the plan is checked
/// again before the summary is saved.
pub fn run(
  context: Context,
  grant: identity.Grant,
  key: String,
  tools_bytes: Int,
  ask: fn(String, fn(String) -> Response) -> Response,
) -> Response {
  let request = Request(key:, tools_bytes:, grant:)
  let ready = fn(plan) {
    case plan {
      Saved(text) -> receipt(text)
      Pay(through, input, bytes) -> {
        use output <- ask(input)
        use text <- content(output, bytes)
        use tx, _ <- history_api.with_claim(context, grant, receipt)
        // A journal write, Stop or another summary can win during the call.
        use current <- result.try(prepare(tx, context, request))
        case current {
          Saved(saved) if saved == text -> Ok(saved)
          Saved(_) -> Error(EventRefused(history.RequestKeyReused))
          Pay(..) if current == plan ->
            sessions.save_summary(tx, grant.turn_id, key, 0 - through, text)
            |> result.map_error(ClaimRefused)
            |> result.replace(text)
          Pay(..) -> Error(EventRefused(history.UnsafeCut))
        }
      }
    }
  }
  // The callback runs after the claim transaction has committed.
  use tx, _ <- history_api.with_claim(context, grant, ready)
  prepare(tx, context, request)
}

fn receipt(text: String) -> Response {
  reply.ok([#("summary", json.string(text))], 200)
}

fn prepare(
  tx: pog.Connection,
  context: Context,
  request: Request,
) -> Result(Plan, NotRecorded) {
  let Request(key:, tools_bytes:, grant:) = request
  let turn_id = grant.turn_id
  use saved <- result.try(history_api.summary_receipt(tx, turn_id, key))
  let suffix = "-" <> int.to_string(tools_bytes)
  case saved {
    Some(#(cut, text)) ->
      case key == "summary--" <> int.to_string(cut) <> suffix {
        True -> Ok(Saved(text))
        False -> Error(EventRefused(history.RequestKeyReused))
      }
    None -> {
      let locked = Context(..context, db: tx, history: history.postgres(tx))
      use plan <- result.try(
        context_plan.plan(locked, turn_id, tools_bytes)
        |> result.map_error(EventRefused),
      )
      case plan {
        history.Summarize(through, source, tokens, bytes) if through < 0 -> {
          let expected = "summary-" <> int.to_string(through) <> suffix
          use <- bool.guard(
            key != expected,
            Error(EventRefused(history.UnsafeCut)),
          )
          use input <- result.map(model_input(source, tokens))
          Pay(through, input, bytes)
        }
        history.Summarize(..) | history.Ready(..) | history.TooLarge(..) ->
          Error(EventRefused(history.UnsafeCut))
      }
    }
  }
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

fn content(
  output: String,
  bytes: Int,
  next: fn(String) -> Response,
) -> Response {
  let decoder = {
    use text <- decode.field("content", decode.string)
    use calls <- decode.field("tool_calls", decode.list(decode.dynamic))
    use cut <- decode.optional_field("cut", False, decode.bool)
    decode.success(#(text, calls, cut))
  }
  case json.parse(output, decoder) {
    Ok(#(text, [], False)) -> {
      let summary = fit(text, bytes)
      use <- bool.lazy_guard(string.trim(summary) == "", fn() {
        reply.problem("empty_summary", 422)
      })
      use <- bool.lazy_guard(string.contains(summary, "\u{0000}"), fn() {
        reply.problem("null_character", 422)
      })
      next(summary)
    }
    _ -> reply.problem("invalid_reply", 422)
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
