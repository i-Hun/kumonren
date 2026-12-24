//// The tools that the hub serves. Every call goes there under the token of the
//// turn: the engine itself has nothing to read or to change.

import agent_loop.{type PortError, type Task, type ToolCall, type ToolReport}
import engine/hub_client.{type Send, type Turn}
import gleam/bit_array
import gleam/crypto
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json.{type Json}
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

const list_results = "list_results"

const read_result = "read_result"

const edit_result = "edit_result"

pub fn all(task: Task) -> List(agent_loop.TurnTool) {
  [agent_loop.report_tool(task), ..results()]
}

/// The tools with which any agent looks after its context. All of them are
/// shared: an edit changes only what the model sees, and the hub does it once
/// for one call.
pub fn results() -> List(agent_loop.TurnTool) {
  [
    agent_loop.shared_tool(
      list_results,
      "List the tool results of this task: the number, the call and the size of each.",
      object([], []),
    ),
    agent_loop.shared_tool(
      read_result,
      "Read an earlier tool result in full, part by part. Use it when a result was shortened, removed or retold.",
      object(
        [
          #("result", field("integer", "The number of the result.")),
          #("offset", field("integer", "The first byte to read, 0 by default.")),
        ],
        ["result"],
      ),
    ),
    agent_loop.shared_tool(
      edit_result,
      "Free your context: change how you see an earlier tool result. The full text stays readable with read_result.",
      object(
        [
          #("result", field("integer", "The number of the result.")),
          #(
            "action",
            json.object([
              #("type", json.string("string")),
              #(
                "enum",
                json.array(["remove", "shorten", "retell"], json.string),
              ),
            ]),
          ),
          #("bytes", field("integer", "For shorten: how many bytes to keep.")),
          #("text", field("string", "For retell: your text instead of it.")),
        ],
        ["result", "action"],
      ),
    ),
  ]
}

/// The arguments of a tool.
pub fn object(
  properties: List(#(String, Json)),
  required: List(String),
) -> Json {
  json.object([
    #("type", json.string("object")),
    #("properties", json.object(properties)),
    #("required", json.array(required, json.string)),
    #("additionalProperties", json.bool(False)),
  ])
}

pub fn field(kind: String, description: String) -> Json {
  json.object([
    #("type", json.string(kind)),
    #("description", json.string(description)),
  ])
}

/// A refusal is a result too: the model reads it and decides what to do.
pub fn run(send: Send, turn: Turn, task: Task, call: ToolCall) -> ToolReport {
  // The loop runs no call of a tool that it was not given.
  use <- run_or(send, turn, call)
  report(send, turn, task, call) |> reported(call)
}

/// Runs a call of `results`, and leaves any other to the agent.
pub fn run_or(
  send: Send,
  turn: Turn,
  call: ToolCall,
  otherwise: fn() -> ToolReport,
) -> ToolReport {
  case call.name {
    name if name == list_results -> listed(send, turn) |> reported(call)
    name if name == read_result ->
      with_arguments(call, read_decoder(), read(send, turn, _))
      |> reported(call)
    name if name == edit_result ->
      with_arguments(call, edit_decoder(), edit(send, turn, call, _))
      |> reported(call)
    _ -> otherwise()
  }
}

pub fn reported(outcome: Result(String, String), call: ToolCall) -> ToolReport {
  case outcome {
    Ok(content) -> agent_loop.returned(call.id, content)
    Error(message) -> agent_loop.errored(call.id, message)
  }
}

pub fn with_arguments(
  call: ToolCall,
  decoder: Decoder(a),
  next: fn(a) -> Result(String, String),
) -> Result(String, String) {
  json.parse(call.arguments, decoder)
  |> result.replace_error("error: invalid arguments")
  |> result.try(next)
}

pub fn described(outcome: Result(a, PortError)) -> Result(a, String) {
  use error <- result.map_error(outcome)
  "error: "
  <> result.unwrap(agent_loop.denied_code(error), "the hub did not answer")
}

fn report(
  send: Send,
  turn: Turn,
  task: Task,
  call: ToolCall,
) -> Result(String, String) {
  use document <- result.try(agent_loop.requested_report(task, call))
  // A read repeats safely, and the call id of the model is not a safe key.
  hub_client.post(
    send,
    turn,
    "tool-calls",
    "tool",
    [#("tool", json.string(call.name)), #("document", json.string(document))],
    decode.at(["content"], decode.string),
  )
  |> described
}

fn listed(send: Send, turn: Turn) -> Result(String, String) {
  let line = {
    use number <- decode.field("result", decode.int)
    use tool <- decode.field("tool", decode.string)
    use arguments <- decode.field("arguments", decode.string)
    use bytes <- decode.field("bytes", decode.int)
    use in_summary <- decode.field("in_summary", decode.bool)
    let summary = case in_summary {
      True -> ", in the summary"
      False -> ""
    }
    decode.success(
      int.to_string(number)
      <> ": "
      <> tool
      <> " "
      <> arguments
      <> ", "
      <> int.to_string(bytes)
      <> " bytes"
      <> summary,
    )
  }
  hub_client.post(
    send,
    turn,
    "list-results",
    "list",
    [],
    decode.at(["results"], decode.list(line)),
  )
  |> result.map(string.join(_, "\n"))
  |> described
}

fn read_decoder() -> Decoder(#(Int, Int)) {
  use number <- decode.field("result", decode.int)
  use offset <- decode.optional_field("offset", 0, decode.int)
  decode.success(#(number, offset))
}

fn read(send: Send, turn: Turn, wanted: #(Int, Int)) -> Result(String, String) {
  let #(number, offset) = wanted
  let part = {
    use content <- decode.field("content", decode.string)
    use next <- decode.field("next", decode.optional(decode.int))
    use total <- decode.field("total_bytes", decode.int)
    let rest = case next {
      Some(next) -> "next offset " <> int.to_string(next)
      None -> "the end"
    }
    decode.success(
      content
      <> "\n[from byte "
      <> int.to_string(offset)
      <> " of "
      <> int.to_string(total)
      <> "; "
      <> rest
      <> "]",
    )
  }
  let body = [#("result", json.int(number)), #("offset", json.int(offset))]
  hub_client.post(send, turn, "read-result", "read", body, part)
  |> described
}

type Edit {
  Edit(result: Int, action: String, bytes: Option(Int), text: Option(String))
}

fn edit_decoder() -> Decoder(Edit) {
  use result <- decode.field("result", decode.int)
  use action <- decode.field("action", decode.string)
  use bytes <- decode.optional_field("bytes", None, decode.optional(decode.int))
  use text <- decode.optional_field(
    "text",
    None,
    decode.optional(decode.string),
  )
  decode.success(Edit(result:, action:, bytes:, text:))
}

fn edit(
  send: Send,
  turn: Turn,
  call: ToolCall,
  edit: Edit,
) -> Result(String, String) {
  let body =
    option.values([
      Some(#("result", json.int(edit.result))),
      Some(#("action", json.string(edit.action))),
      option.map(edit.bytes, fn(bytes) { #("bytes", json.int(bytes)) }),
      option.map(edit.text, fn(text) { #("text", json.string(text)) }),
    ])
  hub_client.post(
    send,
    turn,
    "edit-result",
    "edit-" <> digest(call.id),
    body,
    decode.success("done"),
  )
  |> described
}

/// The loop makes the ids of a turn unique, but a model may put anything into
/// them; a key takes 64 safe characters.
pub fn digest(id: String) -> String {
  crypto.hash(crypto.Sha256, <<id:utf8>>)
  |> bit_array.base16_encode
  |> string.slice(0, 32)
}
