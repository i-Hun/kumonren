//// Wire input to the engine's model route. Only the initial request of a
//// numbered turn reply can carry fresh tool diagnostics.

import gleam/dict
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/option.{type Option, None, Some}
import models

pub type Call {
  SessionSummary(tools_bytes: Int)
  ModelInput(
    input: String,
    show: Bool,
    diagnostics: Option(List(#(String, String))),
  )
}

pub fn decoder(key: String) -> Decoder(#(String, Call)) {
  use model <- decode.field("model", decode.string)
  case key {
    "summary--" <> _ -> {
      use bytes <- decode.field("tools_bytes", decode.int)
      use fields <- decode.then(decode.dict(decode.string, decode.dynamic))
      case bytes >= 0 && dict.size(fields) == 2 {
        True -> decode.success(#(model, SessionSummary(bytes)))
        False -> decode.failure(#(model, SessionSummary(0)), "summary request")
      }
    }
    _ -> {
      use input <- decode.field("input", decode.string)
      use show <- decode.optional_field("show_text", False, decode.bool)
      use diagnostics <- decode.optional_field(
        "tool_diagnostics",
        None,
        decode.map(decode.list(diagnostic()), Some),
      )
      let call = #(model, ModelInput(input:, show:, diagnostics:))
      case diagnostics, numbered(key) {
        None, _ | Some(_), True -> decode.success(call)
        Some(_), False -> decode.failure(call, "numbered model request")
      }
    }
  }
}

pub fn input(
  baseline: String,
  diagnostics: Option(List(#(String, String))),
) -> Result(models.TurnInput, models.Refusal) {
  case diagnostics {
    None -> Ok(models.exact_turn_input(baseline))
    Some(overlays) -> models.turn_input(baseline, overlays)
  }
}

fn numbered(key: String) -> Bool {
  case key {
    "model-" <> suffix ->
      case int.parse(suffix) {
        Ok(number) -> number > 0 && int.to_string(number) == suffix
        Error(Nil) -> False
      }
    _ -> False
  }
}

fn diagnostic() -> Decoder(#(String, String)) {
  use id <- decode.field("call_id", decode.string)
  use text <- decode.field("text", decode.string)
  decode.success(#(id, text))
}
