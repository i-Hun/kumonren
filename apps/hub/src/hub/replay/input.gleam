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
import hub/shared_grant

/// What one batch of the journal keeps for a replay.
pub type Input {
  Opening(
    model: String,
    reports: List(String),
    config: agent_loop.TurnConfig,
    worktree: Bool,
  )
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
  Claimed(agent: String, tools: List(String))
}

/// The text to store. An opening that does not fit the claimed turn is refused.
pub fn metadata(
  model: String,
  agent: String,
  reports: List(String),
  tools: List(String),
) -> Decoder(Option(String)) {
  use input <- decode.then(decoder(Claimed(agent, tools)))
  let shared = agent == shared_grant.agent
  let expected_reports = case shared {
    True -> []
    False -> reports
  }
  case input {
    Opening(model: saved, reports: names, ..)
      if saved != model || names != expected_reports
    -> decode.failure(None, "the claimed turn")
    Opening(..) -> encoded(shared)
    Completion(..) | Reports(_) | Record -> encoded(False)
  }
}

fn encoded(shared: Bool) -> Decoder(Option(String)) {
  use fields <- decode.map(answer.fields_decoder())
  let fields = case shared {
    True -> dict.insert(fields, "profile", json.string(shared_grant.agent))
    False -> fields
  }
  Some("v1:" <> json.to_string(answer.object(fields)))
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
  use profile <- decode.then(opening_profile(purpose))
  use reports <- decode.field("reports", decode.list(decode.string))
  let shared = profile == shared_grant.agent
  use tools <- decode.field("tools", decode.list(tool(shared)))
  use request_limit <- decode.field("request_limit", decode.int)
  use context_window <- decode.field("context_window", decode.int)
  use max_output_tokens <- decode.field("max_output_tokens", decode.int)
  use worktree <- decode.optional_field("worktree", False, decode.bool)
  let catalog_valid = case profile, reports {
    profile, [] if profile == shared_grant.agent ->
      shared_catalog(purpose, tools)
    "personal", [] | "compare_reports", [_, _] -> {
      let names = list.map(tools, fn(tool) { tool.name })
      names != [] && names == list.unique(names)
    }
    _, _ -> False
  }
  let valid =
    string.trim(model) != ""
    && request_limit > 0
    && context_window >= 0
    && max_output_tokens >= 0
    && catalog_valid
    && { !worktree || profile == "personal" }
  let fields = case worktree {
    True -> 9
    False -> 8
  }
  case valid {
    True -> {
      let config =
        agent_loop.turn_config(
          tools:,
          request_limit:,
          context_window:,
          max_output_tokens:,
        )
      let value = Opening(model, reports, config, worktree)
      case agent_loop.needs_tool_search(tools) {
        False -> exact(fields, value)
        True -> {
          use version <- decode.optional_field(
            "tool_search",
            None,
            decode.map(decode.string, Some),
          )
          case version, purpose {
            None, StoredFacts -> exact(fields, value)
            Some("v1"), StoredFacts
            | Some("v1"), Replayable
            | Some("v1"), Claimed(..)
            -> exact(fields + 1, value)
            None, Replayable
            | None, Claimed(..)
            | Some(_), StoredFacts
            | Some(_), Replayable
            | Some(_), Claimed(..)
            -> decode.failure(Record, "a supported tool search version")
          }
        }
      }
    }
    False -> decode.failure(Record, "a supported opening")
  }
}

fn opening_profile(purpose: Purpose) -> Decoder(String) {
  use profile <- decode.field("profile", decode.string)
  case purpose {
    // Engines without reports write "personal". Only the signed grant can
    // identify that wire opening as shared; stored openings say so explicitly.
    Claimed(agent, _) if agent == shared_grant.agent ->
      case profile {
        "personal" -> decode.success(shared_grant.agent)
        _ -> decode.failure(profile, "the shared opening wire profile")
      }
    Claimed(agent, _) if profile != agent ->
      decode.failure(profile, "the claimed profile")
    Claimed(..) | StoredFacts | Replayable -> decode.success(profile)
  }
}

fn shared_catalog(purpose: Purpose, tools: List(agent_loop.TurnTool)) -> Bool {
  let allowed = case tools {
    [] -> True
    [tool] ->
      tool.name == shared_grant.create_card && tool.mode != agent_loop.shared
    _ -> False
  }
  allowed
  && case purpose {
    Claimed(_, granted) -> list.map(tools, fn(tool) { tool.name }) == granted
    StoredFacts | Replayable -> True
  }
}

fn tool(shared: Bool) -> Decoder(agent_loop.TurnTool) {
  use name <- decode.field("name", decode.string)
  use description <- decode.field("description", decode.string)
  use parameters <- decode.field("parameters", decode.string)
  use exclusive <- decode.field("exclusive", decode.bool)
  let make = case exclusive, shared {
    True, True -> agent_loop.recorded_tool
    True, False -> agent_loop.exclusive_tool
    False, _ -> agent_loop.shared_tool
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
