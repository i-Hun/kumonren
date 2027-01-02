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

/// The hub numbers the results of earlier turns from here.
const earlier_numbers = 1_000_000

const edit_result = "edit_result"

/// The tools of the agent that compares reports.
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
      "List tool results: number, call and size, with earlier server calls.",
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
  report(send, turn, task, call)
  |> reported(call, report_problem_to_string)
}

/// Runs a call of `results`, and leaves any other to the agent.
pub fn run_or(
  send: Send,
  turn: Turn,
  call: ToolCall,
  otherwise: fn() -> ToolReport,
) -> ToolReport {
  case call.name {
    name if name == list_results ->
      listed(send, turn) |> reported(call, problem_to_string)
    name if name == read_result ->
      with_arguments(call, read_decoder(), read(send, turn, _))
      |> reported(call, problem_to_string)
    name if name == edit_result ->
      with_arguments(call, edit_decoder(), edit(send, turn, call, _))
      |> reported(call, problem_to_string)
    _ -> otherwise()
  }
}

/// Why the hub did not serve a call of a tool.
pub type Problem {
  InvalidArguments(json.DecodeError)
  HubRefused(PortError)
}

/// What to tell the model.
pub fn problem_to_string(problem: Problem) -> String {
  case problem {
    InvalidArguments(_) -> "error: invalid arguments"
    HubRefused(error) ->
      "error: "
      <> option.unwrap(agent_loop.denied_code(error), "the hub did not answer")
  }
}

/// A failed call is a report too, with the words of `to_string` for the model.
pub fn reported(
  outcome: Result(String, problem),
  call: ToolCall,
  to_string: fn(problem) -> String,
) -> ToolReport {
  case outcome {
    Ok(content) -> agent_loop.returned(call.id, content)
    Error(problem) -> agent_loop.errored(call.id, to_string(problem))
  }
}

pub fn with_arguments(
  call: ToolCall,
  decoder: Decoder(a),
  next: fn(a) -> Result(String, Problem),
) -> Result(String, Problem) {
  arguments(call, decoder) |> result.try(next)
}

/// What the model gave as the arguments of a call.
pub fn arguments(call: ToolCall, decoder: Decoder(a)) -> Result(a, Problem) {
  json.parse(call.arguments, decoder) |> result.map_error(InvalidArguments)
}

type ReportProblem {
  InvalidRequest(agent_loop.InvalidReportRequest)
  NotRead(Problem)
}

fn report_problem_to_string(problem: ReportProblem) -> String {
  case problem {
    InvalidRequest(invalid) -> agent_loop.report_request_to_string(invalid)
    NotRead(problem) -> problem_to_string(problem)
  }
}

fn report(
  send: Send,
  turn: Turn,
  task: Task,
  call: ToolCall,
) -> Result(String, ReportProblem) {
  use document <- result.try(
    agent_loop.requested_report(task, call) |> result.map_error(InvalidRequest),
  )
  // A read repeats safely, and the call id of the model is not a safe key.
  hub_client.post(
    send,
    turn,
    "tool-calls",
    "tool",
    [#("tool", json.string(call.name)), #("document", json.string(document))],
    decode.at(["content"], decode.string),
  )
  |> result.map_error(HubRefused)
  |> result.map_error(NotRead)
}

fn listed(send: Send, turn: Turn) -> Result(String, Problem) {
  let line = {
    use number <- decode.field("result", decode.int)
    use tool <- decode.field("tool", decode.string)
    use arguments <- decode.field("arguments", decode.string)
    use bytes <- decode.field("bytes", decode.int)
    use in_summary <- decode.field("in_summary", decode.bool)
    let summary = case number >= earlier_numbers, in_summary {
      True, _ -> ", earlier turn"
      False, True -> ", in the summary"
      False, False -> ""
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
  |> result.map_error(HubRefused)
}

fn read_decoder() -> Decoder(#(Int, Int)) {
  use number <- decode.field("result", decode.int)
  use offset <- decode.optional_field("offset", 0, decode.int)
  decode.success(#(number, offset))
}

fn read(
  send: Send,
  turn: Turn,
  wanted: #(Int, Int),
) -> Result(String, Problem) {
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
  |> result.map_error(HubRefused)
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
) -> Result(String, Problem) {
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
  |> result.map_error(HubRefused)
}

/// The loop makes the ids of a turn unique, but a model may put anything into
/// them; a key takes 64 safe characters.
pub fn digest(id: String) -> String {
  sha256(id) |> string.slice(0, 32)
}

pub fn sha256(text: String) -> String {
  crypto.hash(crypto.Sha256, <<text:utf8>>) |> bit_array.base16_encode
}
