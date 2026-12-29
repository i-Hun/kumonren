//// Only the facts that cannot be recovered from the journal or the paid
//// answer. Never save an engine request, a token or a sandbox address.

import agent_loop
import gleam/dict
import gleam/dynamic/decode.{type Decoder}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/answer

/// What one batch of the journal keeps for a replay.
pub type Input {
  Opening(model: String, reports: List(String), config: agent_loop.TurnConfig)
  Completion(number: Int, maximum: Int, finish: agent_loop.Finish)
  Reports(List(Report))
  Record
}

/// How a call ended. Its text is in the journal already.
pub type Report {
  Report(call_id: String, outcome: String)
}

type Purpose {
  StoredFacts
  Replayable
}

/// The text to store. An opening that does not fit the claimed turn is refused.
pub fn metadata(
  model: String,
  agent: String,
  reports: List(String),
) -> Decoder(Option(String)) {
  use input <- decode.then(decoder(Replayable))
  case input {
    Opening(saved, names, _) if saved != model || names != reports ->
      decode.failure(None, "the claimed turn")
    Opening(_, _, _) -> {
      use profile <- decode.field("profile", decode.string)
      case profile == agent {
        True -> encoded()
        False -> decode.failure(None, "the claimed profile")
      }
    }
    Completion(..) | Reports(_) | Record -> encoded()
  }
}

fn encoded() -> Decoder(Option(String)) {
  use tree <- decode.map(answer.tree_decoder())
  Some("v1:" <> json.to_string(tree))
}

/// Why a stored text cannot be replayed.
pub type InputError {
  /// Another version wrote it, or none.
  OtherVersion
  NotDecoded(json.DecodeError)
}

/// The model and reports of a legacy opening remain valid evidence.
pub fn read(text: String) -> Result(Input, InputError) {
  parse(text, StoredFacts)
}

/// An unmarked large catalog predates discovery and cannot reproduce requests.
pub fn read_for_replay(text: String) -> Result(Input, InputError) {
  parse(text, Replayable)
}

fn parse(text: String, purpose: Purpose) -> Result(Input, InputError) {
  case text {
    "v1:" <> body ->
      json.parse(body, decoder(purpose)) |> result.map_error(NotDecoded)
    _ -> Error(OtherVersion)
  }
}

/// All fields are required. Reject extras rather than copying arbitrary JSON.
fn exact(count: Int, value: a) -> Decoder(a) {
  use fields <- decode.then(decode.dict(decode.string, decode.dynamic))
  case dict.size(fields) == count {
    True -> decode.success(value)
    False -> decode.failure(value, "no other fields")
  }
}

fn decoder(purpose: Purpose) -> Decoder(Input) {
  use kind <- decode.field("kind", decode.string)
  case kind {
    "opening" -> opening(purpose)
    "completion" -> {
      use number <- decode.field("number", decode.int)
      use maximum <- decode.field("max_output_tokens", decode.int)
      use finish <- decode.field("finish", decode.string)
      case finish {
        "stop" -> exact(4, Completion(number, maximum, agent_loop.stopped))
        "tool_use" -> exact(4, Completion(number, maximum, agent_loop.tool_use))
        "length" ->
          exact(4, Completion(number, maximum, agent_loop.length_limit))
        _ -> decode.failure(Record, "a completion finish")
      }
    }
    "reports" -> {
      use reports <- decode.field("reports", decode.list(report()))
      exact(2, Reports(reports))
    }
    "record" -> exact(1, Record)
    _ -> decode.failure(Record, "a known replay input")
  }
}

fn opening(purpose: Purpose) -> Decoder(Input) {
  use model <- decode.field("model", decode.string)
  use profile <- decode.field("profile", decode.string)
  use reports <- decode.field("reports", decode.list(decode.string))
  use tools <- decode.field("tools", decode.list(tool()))
  use request_limit <- decode.field("request_limit", decode.int)
  use context_window <- decode.field("context_window", decode.int)
  use max_output_tokens <- decode.field("max_output_tokens", decode.int)
  let names = list.map(tools, fn(tool) { tool.name })
  let valid =
    string.trim(model) != ""
    && request_limit > 0
    && context_window >= 0
    && max_output_tokens >= 0
    && names != []
    && names == list.unique(names)
  case profile, reports, valid {
    "personal", [], True | "compare_reports", [_, _], True -> {
      let config =
        agent_loop.turn_config(
          tools:,
          request_limit:,
          context_window:,
          max_output_tokens:,
        )
      let value = Opening(model, reports, config)
      case agent_loop.needs_tool_search(tools) {
        False -> exact(8, value)
        True -> {
          use version <- decode.optional_field(
            "tool_search",
            None,
            decode.map(decode.string, Some),
          )
          case version, purpose {
            None, StoredFacts -> exact(8, value)
            Some("v1"), StoredFacts | Some("v1"), Replayable -> exact(9, value)
            None, Replayable | Some(_), StoredFacts | Some(_), Replayable ->
              decode.failure(Record, "a supported tool search version")
          }
        }
      }
    }
    _, _, _ -> decode.failure(Record, "a supported opening")
  }
}

fn tool() -> Decoder(agent_loop.TurnTool) {
  use name <- decode.field("name", decode.string)
  use description <- decode.field("description", decode.string)
  use parameters <- decode.field("parameters", decode.string)
  use exclusive <- decode.field("exclusive", decode.bool)
  let make = case exclusive {
    True -> agent_loop.exclusive_tool
    False -> agent_loop.shared_tool
  }
  let schema = decode.dict(decode.string, answer.tree_decoder())
  case json.parse(parameters, schema), string.trim(name) {
    Ok(fields), name if name != "" ->
      exact(4, make(name, description, json.object(dict.to_list(fields))))
    _, _ -> decode.failure(make("", "", json.null()), "a tool schema")
  }
}

fn report() -> Decoder(Report) {
  use call_id <- decode.field("call_id", decode.string)
  use outcome <- decode.field("outcome", decode.string)
  exact(2, Report(call_id, outcome))
}
