//// The journal of a turn, kept by the hub. What is written here before it is
//// done tells the next engine what a killed one did.

import agent_loop.{type Message, type PortError, type TurnEntry}
import engine/hub_client.{type Send, type Turn}
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json.{type Json}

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

/// `position` is the number of the entries before these: the same place in the
/// journal has the same key, so a repeat writes nothing twice.
pub fn record(
  send: Send,
  turn: Turn,
  position: Int,
  entries: List(TurnEntry),
) -> Result(Nil, PortError) {
  let key = "journal-" <> int.to_string(position)
  write(send, turn, key, json.array(entries, entry_json))
}

/// The summary that replaces the steps up to `through` in the working copy.
pub fn record_summary(
  send: Send,
  turn: Turn,
  through: Int,
  text: String,
) -> Result(Nil, PortError) {
  let summary =
    object("summary", [
      #("through", json.int(through)),
      #("text", json.string(text)),
    ])
  let key = "summary-" <> int.to_string(through)
  write(send, turn, key, json.preprocessed_array([summary]))
}

fn write(
  send: Send,
  turn: Turn,
  key: String,
  events: Json,
) -> Result(Nil, PortError) {
  hub_client.post(
    send,
    turn,
    "events",
    key,
    [#("events", events)],
    decode.success(Nil),
  )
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
    tool_result: fn(call_id, content) {
      object("tool_result", [
        #("call_id", json.string(call_id)),
        #("content", json.string(content)),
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
      use calls <- decode.field(
        "tool_calls",
        decode.list(hub_client.call_decoder()),
      )
      decode.success(agent_loop.assistant_message(text, reasoning, calls))
    }
    "tool_result" -> {
      use call_id <- decode.field("call_id", decode.string)
      use content <- decode.field("content", decode.string)
      decode.success(agent_loop.tool_result_message(call_id, content))
    }
    _ -> decode.failure(agent_loop.user_message(""), "a known kind")
  }
}
