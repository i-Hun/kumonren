//// Plan steps store the reason the engine saw. Interpret only the
//// hub's formats here, never the contents of a tool message or an agent reply.

import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/send_reply

pub type Reason {
  OutcomeUnknown
  ToolError(message: String)
  ToolSilent
  ToolNeedsInput
  HiddenError
  HiddenAnswer
  TooLarge(bytes: String, limit: String)
  GatewayFailed
  GatewayUnclear
  Refused(code: String)
  Rejected(status: String)
  NoAnswer(minutes: String)
  Unchanged(place: String, value: String, minutes: String)
  Missing(place: String, expected: String)
  Mismatch(place: String, value: String, expected: String)
  Other(text: String)
}

pub fn read(text: String) -> Reason {
  case text {
    "nobody knows whether it was made" -> OutcomeUnknown
    "the tool failed: " <> message -> ToolError(message)
    "the tool failed, without a text" -> ToolSilent
    "the tool needs input that we cannot give" -> ToolNeedsInput
    "the tool failed. Its message is not shown: it is not what the tool is allowed to show" ->
      HiddenError
    "done. The answer is not shown: it is not what the tool is allowed to show" ->
      HiddenAnswer
    "done. The answer is not here: it has " <> size -> {
      let parsed = {
        use #(bytes, limit) <- result.try(string.split_once(
          size,
          " bytes, the limit is ",
        ))
        use _ <- result.try(int.parse(bytes))
        use _ <- result.map(int.parse(limit))
        TooLarge(bytes, limit)
      }
      result.unwrap(parsed, Other(text))
    }
    "not sent: the gateway failed" -> GatewayFailed
    "not sent: the gateway gave no clear answer" -> GatewayUnclear
    "not sent: the hub refused it: " <> code -> Refused(code)
    "not done: the answer was HTTP " <> rest -> {
      let parsed = {
        use #(status, _) <- result.try(string.split_once(rest, " "))
        use number <- result.map(int.parse(status))
        case send_reply.rejected(number) == text {
          True -> Rejected(status)
          False -> Other(text)
        }
      }
      result.unwrap(parsed, Other(text))
    }
    "there was no answer after " <> rest ->
      minutes(rest) |> option.map(NoAnswer) |> option.unwrap(Other(text))
    "the answer " <> check -> condition("", check, text)
    "/" <> _ -> {
      case string.split_once(text, " ") {
        Ok(#(place, check)) -> condition(place, check, text)
        Error(Nil) -> Other(text)
      }
    }
    _ -> Other(text)
  }
}

fn minutes(text: String) -> Option(String) {
  case string.split_once(text, " ") {
    Ok(#(amount, "minutes")) ->
      int.parse(amount) |> result.replace(amount) |> option.from_result
    _ -> None
  }
}

/// A pointer can contain spaces. JSON values can themselves say "and not"
/// or "after", so only split a value at its actual end.
fn condition(place: String, check: String, text: String) -> Reason {
  let parsed = case check {
    "is not there or no simple value. Expected " <> expected ->
      Some(Missing(place, expected))
    "is " <> pair -> {
      use #(value, expected) <- option.map(split_value(pair, " and not "))
      Mismatch(place, value, expected)
    }
    "was still " <> rest -> {
      use #(value, time) <- option.then(split_value(rest, " after "))
      use amount <- option.map(minutes(time))
      Unchanged(place, value, amount)
    }
    _ -> None
  }
  case parsed, place {
    Some(reason), _ -> reason
    None, "" -> Other(text)
    None, _ ->
      case string.split_once(check, " ") {
        Ok(#(word, rest)) -> condition(place <> " " <> word, rest, text)
        Error(Nil) -> Other(text)
      }
  }
}

fn split_value(text: String, separator: String) -> Option(#(String, String)) {
  case string.split(text, separator) {
    [value, rest] -> Some(#(value, rest))
    [first, ..rest] -> boundary(first, rest, separator)
    [] -> None
  }
}

fn boundary(
  value: String,
  parts: List(String),
  separator: String,
) -> Option(#(String, String)) {
  case parts {
    [] -> None
    [part, ..rest] ->
      case json.parse(value, decode.dynamic) {
        Ok(_) -> Some(#(value, string.join(parts, separator)))
        Error(_) -> boundary(value <> separator <> part, rest, separator)
      }
  }
}

pub fn to_json(reason: Reason) -> json.Json {
  let #(code, params) = case reason {
    OutcomeUnknown -> #("outcome_unknown", [])
    ToolError(message) -> #("tool_error", [#("message", message)])
    ToolSilent -> #("tool_silent", [])
    ToolNeedsInput -> #("tool_needs_input", [])
    HiddenError -> #("hidden_error", [])
    HiddenAnswer -> #("hidden_answer", [])
    TooLarge(bytes, limit) -> #("too_large", [
      #("bytes", bytes),
      #("limit", limit),
    ])
    GatewayFailed -> #("gateway_failed", [])
    GatewayUnclear -> #("gateway_unclear", [])
    Refused(code) -> #("refused", [#("code", code)])
    Rejected(status) -> #("rejected", [#("status", status)])
    NoAnswer(minutes) -> #("no_answer", [#("minutes", minutes)])
    Unchanged(place, value, minutes) -> #("unchanged", [
      #("place", place),
      #("value", value),
      #("minutes", minutes),
    ])
    Missing(place, expected) -> #("missing", [
      #("place", place),
      #("expected", expected),
    ])
    Mismatch(place, value, expected) -> #("mismatch", [
      #("place", place),
      #("value", value),
      #("expected", expected),
    ])
    Other(text) -> #("other", [#("text", text)])
  }
  json.object([
    #("code", json.string(code)),
    #(
      "params",
      json.object(list.map(params, fn(pair) { #(pair.0, json.string(pair.1)) })),
    ),
  ])
}
