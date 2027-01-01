//// The journal of a turn, kept by the hub. What is written here before it is
//// done tells the next engine what a killed one did.

import agent_loop.{type Message, type PortError, type TurnEntry}
import engine/hub_client.{type Send, type Turn}
import engine/wire
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}

/// Every entry since the turn began, also those of earlier engines. Empty for a
/// new turn.
pub fn read(send: Send, turn: Turn) -> Result(List(TurnEntry), PortError) {
  hub_client.post(
    send,
    turn,
    "history",
    "history",
    [],
    decode.at(["entries"], decode.list(entry_decoder())),
  )
}

/// Only the inputs to the loop that cannot be read from the events or from
/// the model's saved answer.
pub type Replay {
  Opening(agent_loop.TurnConfig)
  WorktreeOpening(agent_loop.TurnConfig)
  Completion(number: Int, max_output_tokens: Int, finish: agent_loop.Finish)
  Reports(List(agent_loop.ToolReport))
  Record
}

/// Only recording a correction as a user message takes it out of the inbox.
pub fn steering(
  send: Send,
  turn: Turn,
) -> Result(List(#(Int, String)), PortError) {
  let message = {
    use sequence <- decode.field("sequence", decode.int)
    use text <- decode.field("text", decode.string)
    decode.success(#(sequence, text))
  }
  hub_client.post(
    send,
    turn,
    "steering",
    "steering",
    [],
    decode.at(["messages"], decode.list(message)),
  )
}

/// `position` is the number of the entries before these: the same place in the
/// journal has the same key, so a repeat writes nothing twice.
pub fn record(
  send: Send,
  turn: Turn,
  position: Int,
  entries: List(TurnEntry),
  replay: Replay,
  corrections: List(#(Int, String)),
) -> Result(Nil, PortError) {
  let key = "journal-" <> int.to_string(position)
  let events =
    list.append(list.map(entries, entry_json), list.map(corrections, user))
  write(send, turn, key, [
    #("events", json.preprocessed_array(events)),
    #("replay", replay_json(turn, replay)),
  ])
}

fn replay_json(turn: Turn, replay: Replay) -> Json {
  case replay {
    Opening(config) | WorktreeOpening(config) -> {
      let worktree = case replay {
        WorktreeOpening(_) -> [#("worktree", json.bool(True))]
        Opening(_) | Completion(..) | Reports(_) | Record -> []
      }
      let profile = case turn.reports {
        [] -> "personal"
        [_, ..] -> "compare_reports"
      }
      let discovery = case agent_loop.needs_tool_search(config.tools) {
        True -> [#("tool_search", json.string("v1"))]
        False -> []
      }
      object("opening", [
        #("model", json.string(turn.model)),
        #("profile", json.string(profile)),
        #("reports", json.array(turn.reports, json.string)),
        #("request_limit", json.int(config.request_limit)),
        #("context_window", json.int(config.context_window)),
        #("max_output_tokens", json.int(config.max_output_tokens)),
        #("tools", json.array(config.tools, tool_json)),
        ..list.append(discovery, worktree)
      ])
    }
    Completion(number, max_output_tokens, finish) ->
      object("completion", [
        #("number", json.int(number)),
        #("max_output_tokens", json.int(max_output_tokens)),
        #("finish", json.string(agent_loop.finish_reason(finish))),
      ])
    Reports(reports) ->
      object("reports", [#("reports", json.array(reports, report_json))])
    Record -> object("record", [])
  }
}

fn tool_json(tool: agent_loop.TurnTool) -> Json {
  json.object([
    #("name", json.string(tool.name)),
    #("description", json.string(tool.description)),
    #("parameters", json.string(json.to_string(tool.parameters))),
    #("exclusive", json.bool(tool.mode != agent_loop.shared)),
  ])
}

fn report_json(report: agent_loop.ToolReport) -> Json {
  json.object([
    #("call_id", json.string(report.call_id)),
    #("outcome", json.string(agent_loop.report_outcome(report))),
  ])
}

/// A local checkpoint, or an exact echo of a session summary the hub saved.
pub fn record_summary(
  send: Send,
  turn: Turn,
  key: String,
  through: Int,
  text: String,
) -> Result(Nil, PortError) {
  let summary =
    object("summary", [
      #("through", json.int(through)),
      #("text", json.string(text)),
    ])
  write(send, turn, key, [#("events", json.preprocessed_array([summary]))])
}

fn write(
  send: Send,
  turn: Turn,
  key: String,
  fields: List(#(String, Json)),
) -> Result(Nil, PortError) {
  hub_client.post(send, turn, "events", key, fields, decode.success(Nil))
}

fn entry_json(entry: TurnEntry) -> Json {
  let mark = fn(kind, call_id) {
    object(kind, [#("call_id", json.string(call_id))])
  }
  agent_loop.read_entry(
    entry,
    said: message_json,
    dispatched: mark("started", _),
    held: mark("held", _),
  )
}

fn message_json(message: Message) -> Json {
  let text = fn(kind, text) { object(kind, [#("text", json.string(text))]) }
  agent_loop.read_message(
    message,
    system: text("system", _),
    user: text("user", _),
    assistant: fn(text, reasoning, calls) {
      object("assistant", [
        #("text", json.string(text)),
        #("reasoning", json.string(reasoning)),
        #("tool_calls", json.array(calls, call_json)),
      ])
    },
    tool_result: fn(call_id, content, image) {
      let image = case image {
        None -> []
        Some(name) -> [#("image", json.string(name))]
      }
      object("tool_result", [
        #("call_id", json.string(call_id)),
        #("content", json.string(content)),
        ..image
      ])
    },
  )
}

fn object(kind: String, fields: List(#(String, Json))) -> Json {
  json.object([#("kind", json.string(kind)), ..fields])
}

fn call_json(call: agent_loop.ToolCall) -> Json {
  json.object([
    #("id", json.string(call.id)),
    #("name", json.string(call.name)),
    #("arguments", json.string(call.arguments)),
  ])
}

fn entry_decoder() -> Decoder(TurnEntry) {
  use kind <- decode.field("kind", decode.string)
  let call_id = decode.at(["call_id"], decode.string)
  case kind {
    "started" -> call_id |> decode.map(agent_loop.dispatched)
    "held" -> call_id |> decode.map(agent_loop.held)
    _ -> message_decoder() |> decode.map(agent_loop.said)
  }
}

/// A message as the hub writes it in the journal and in the working copy.
pub fn message_decoder() -> Decoder(Message) {
  use kind <- decode.field("kind", decode.string)
  let text = decode.at(["text"], decode.string)
  case kind {
    "system" -> text |> decode.map(agent_loop.system_message)
    "user" -> text |> decode.map(agent_loop.user_message)
    "assistant" -> {
      use text <- decode.field("text", decode.string)
      // Entries written before the reasoning was kept have none.
      use reasoning <- decode.optional_field("reasoning", "", decode.string)
      use calls <- decode.field("tool_calls", decode.list(wire.call_decoder()))
      decode.success(agent_loop.assistant_message(text, reasoning, calls))
    }
    "tool_result" -> {
      use call_id <- decode.field("call_id", decode.string)
      use content <- decode.field("content", decode.string)
      // Most results show none, and older entries do not know the field.
      use image <- decode.optional_field(
        "image",
        None,
        decode.map(decode.string, Some),
      )
      decode.success(agent_loop.tool_result_message(call_id, content, image))
    }
    _ -> decode.failure(agent_loop.user_message(""), "a known kind")
  }
}

fn user(message: #(Int, String)) -> Json {
  let #(sequence, text) = message
  object("user", [
    #("text", json.string(text)),
    #("sequence", json.int(sequence)),
  ])
}
