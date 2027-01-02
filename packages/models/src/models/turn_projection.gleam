//// The distinction is set at the numbered turn endpoint, not by the provider.

import gleam/bit_array
import gleam/bool
import gleam/dict
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import models/domain
import models/input

pub opaque type TurnInput {
  Exact(text: String)
  Recoverable(baseline: String, outbound: String, projected: Bool)
}

pub type Invalid {
  InvalidBaseline
  InvalidDiagnostics
}

pub fn exact(text: String) -> TurnInput {
  Exact(text)
}

pub fn outbound(input: TurnInput) -> String {
  case input {
    Exact(text) -> text
    Recoverable(outbound:, ..) -> outbound
  }
}

pub fn baseline(input: TurnInput) -> String {
  case input {
    Exact(text) -> text
    Recoverable(baseline:, ..) -> baseline
  }
}

pub fn is_exact(input: TurnInput) -> Bool {
  case input {
    Exact(..) -> True
    Recoverable(..) -> False
  }
}

pub fn baseline_only(input: TurnInput) -> Bool {
  case input {
    Exact(..) -> False
    Recoverable(projected:, ..) -> !projected
  }
}

pub fn digest(turn: TurnInput, route: domain.Route) -> String {
  let exact = domain.request_digest(route, outbound(turn))
  case turn {
    Recoverable(projected: True, ..) ->
      prefix(turn, route) <> domain.compact_digest(exact)
    Exact(..) | Recoverable(projected: False, ..) -> exact
  }
}

fn prefix(turn: TurnInput, route: domain.Route) -> String {
  "turn-v1:" <> domain.request_digest(route, baseline(turn)) <> ":"
}

pub fn can_recover(
  turn: TurnInput,
  route: domain.Route,
  stored: String,
) -> Bool {
  baseline_only(turn)
  && string.code_unit_size(stored) == 116
  && string.starts_with(stored, prefix(turn, route))
}

pub fn build(
  baseline: String,
  diagnostics: List(#(String, String)),
) -> Result(TurnInput, Invalid) {
  use <- bool.guard(
    diagnostics == [],
    Ok(Recoverable(baseline, baseline, False)),
  )
  use checked <- result.try(
    input.parse(baseline) |> result.replace_error(InvalidBaseline),
  )
  use <- bool.guard(!list.all(diagnostics, valid), Error(InvalidDiagnostics))
  let replacements = dict.from_list(diagnostics)
  use <- bool.guard(
    dict.size(replacements) != list.length(diagnostics),
    Error(InvalidDiagnostics),
  )
  let content = input.content(checked)
  let #(tail, earlier) =
    list.split_while(list.reverse(content.messages), fn(message) {
      case message {
        input.Assistant(..) -> False
        input.Text(..) | input.ToolResult(..) -> True
      }
    })
  use calls <- result.try(case earlier {
    [input.Assistant(calls:, ..), ..] -> Ok(calls)
    [] | [input.Text(..), ..] | [input.ToolResult(..), ..] ->
      Error(InvalidDiagnostics)
  })
  let eligible =
    list.filter_map(tail, fn(message) {
      case message {
        input.ToolResult(call_id:, image:, ..) -> Ok(#(call_id, image))
        input.Assistant(..) | input.Text(..) -> Error(Nil)
      }
    })
  let calls = list.group(calls, fn(call) { call.id })
  let eligible = list.group(eligible, fn(result) { result.0 })
  use <- bool.guard(
    !list.all(diagnostics, fn(pair) {
      case dict.get(calls, pair.0) {
        Ok([input.ToolCall(name: "call_tool", ..)]) ->
          dict.get(eligible, pair.0) == Ok([#(pair.0, None)])
        Ok(_) | Error(Nil) -> False
      }
    }),
    Error(InvalidDiagnostics),
  )
  let start = list.length(earlier)
  let replacements =
    list.index_map(list.reverse(tail), fn(message, index) {
      case message {
        input.ToolResult(call_id:, image: None, ..) ->
          dict.get(replacements, call_id)
          |> result.map(fn(text) { #(start + index, text) })
        input.Assistant(..)
        | input.Text(..)
        | input.ToolResult(image: Some(_), ..) -> Error(Nil)
      }
    })
    |> result.values
    |> dict.from_list
  use outbound <- result.try(rewrite(baseline, replacements))
  Ok(Recoverable(baseline, outbound, True))
}

fn valid(entry: #(String, String)) -> Bool {
  let text_bytes = bit_array.byte_size(<<entry.1:utf8>>)
  entry.0 != "" && text_bytes > 0 && text_bytes <= 20_100
}

// Preserve other message fields, including past call names before normalization.
fn rewrite(
  baseline: String,
  replacements: dict.Dict(Int, String),
) -> Result(String, Invalid) {
  let tree = input.tree_decoder()
  let decoder = {
    use tools <- decode.optional_field("tools", None, decode.map(tree, Some))
    use messages <- decode.field(
      "messages",
      decode.list(decode.dict(decode.string, tree)),
    )
    let messages =
      list.index_map(messages, fn(message, index) {
        let message = case dict.get(replacements, index) {
          Ok(text) -> dict.insert(message, "content", json.string(text))
          Error(Nil) -> message
        }
        json.object(dict.to_list(message))
      })
    let tools = case tools {
      None -> []
      Some(tools) -> [#("tools", tools)]
    }
    decode.success(
      json.to_string(
        json.object([#("messages", json.preprocessed_array(messages)), ..tools]),
      ),
    )
  }
  json.parse(baseline, decoder) |> result.replace_error(InvalidBaseline)
}
