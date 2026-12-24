//// The tool `call_tools`: calls of found tools out of a file of the sandbox, many
//// of them or one with long arguments. The answers go to another file, so
//// neither passes through the model. The hub asks the person once for the whole
//// list and keeps a record of every call, so the list may always be run again.

import agent_loop.{
  type SandboxFailure, type SandboxOutput, type ToolCall, type ToolReport,
  type TurnTool,
}
import engine/hub_client.{type Send, type Turn}
import engine/sending.{type Answer, Done, Failed, Ready, Waiting}
import gleam/bit_array
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/int
import gleam/json
import gleam/list
import gleam/result
import gleam/string

pub const name = "call_tools"

/// Bytes of the file with the calls. As JSON inside of JSON it fits into a
/// request to the hub.
const file_limit = 1_000_000

/// A server has other clients too.
const at_once = 8

/// How often running calls are looked at.
const poll_ms = 1000

/// Characters of the answers that the model sees at once, to learn their form.
const shown = 1000

const description =
  "Call found tools from a file: many calls, or one with long arguments, such as the contents of files. Write a script that makes the file, instead of writing the calls yourself. Each line of it is {\"tool\": ..., \"arguments\": {...}}. The answers go to another file, a line for each call in the same order: {\"answer\": \"...\"} or {\"error\": \"...\"}, where an answer is the text of the tool, often JSON itself. Up to 1000 calls, and several run at the same time: a call that needs the answer of another goes into a later file. If a person has to allow some of them, they see all of those first and answer once."

/// Offered when the hub knows it, to an agent with a sandbox.
pub fn offered(turn: Turn) -> List(TurnTool) {
  case list.contains(turn.tools, name) {
    True -> [
      agent_loop.recorded_tool(
        name,
        description,
        sending.object([
          #("calls", "string", "The file with the calls."),
          #("answers", "string", "The file to write the answers to."),
        ]),
      ),
    ]
    False -> []
  }
}

type Run =
  fn(String, Int) -> Result(SandboxOutput, SandboxFailure)

/// Runs a call of `call_tools`, and leaves any other to the agent.
pub fn run_or(
  send: Send,
  turn: Turn,
  run: Run,
  call: ToolCall,
  otherwise: fn() -> ToolReport,
) -> ToolReport {
  case call.name == name {
    False -> otherwise()
    True ->
      case read(run, call) {
        Error(message) -> agent_loop.errored(call.id, message)
        Ok(#(calls, path)) -> {
          let batch = agent_loop.tool_call(id: call.id, name:, arguments: calls)
          case sending.request(send, turn, batch, whole: False) {
            Waiting -> agent_loop.needs_human(call.id)
            Done(content) -> agent_loop.returned(call.id, content)
            Failed(message) -> agent_loop.errored(call.id, message)
            Ready ->
              case make(send, turn, batch) {
                Ok(answers) -> save(run, call, path, answers)
                Error(Nil) -> agent_loop.needs_human(call.id)
              }
          }
        }
      }
  }
}

/// The text of the file with the calls, and where the answers go.
fn read(run: Run, call: ToolCall) -> Result(#(String, String), String) {
  let paths = {
    use calls <- decode.field("calls", decode.string)
    use answers <- decode.field("answers", decode.string)
    decode.success(#(calls, answers))
  }
  use #(calls, answers) <- result.try(
    json.parse(call.arguments, paths)
    |> result.replace_error("error: invalid arguments"),
  )
  use content <- result.try(agent_loop.read_sandbox_file(
    run,
    calls,
    file_limit,
  ))
  bit_array.to_string(content)
  |> result.map(fn(text) { #(text, answers) })
  |> result.replace_error(calls <> " is not UTF-8 text")
}

/// Makes the calls of the list, a few at once. An error means that one of them
/// needs a person after all: its tool began to ask a moment ago.
fn make(send: Send, turn: Turn, batch: ToolCall) -> Result(List(Answer), Nil) {
  let answers = process.new_subject()
  let make_one = fn(call: ToolCall) {
    let answer = sending.request(send, turn, call, whole: True)
    process.send(answers, #(call.id, answer))
    agent_loop.returned(call.id, "")
  }
  let together =
    agent_loop.execute_in_processes(make_one, fn() { False }, poll_ms)
  string.split(batch.arguments, "\n")
  |> list.filter(fn(line) { string.trim(line) != "" })
  |> list.index_map(fn(line, index) {
    agent_loop.tool_call(
      id: batch.id <> "/" <> int.to_string(index + 1),
      name: "call_tool",
      arguments: line,
    )
  })
  |> list.sized_chunk(at_once)
  |> list.try_map(fn(calls) {
    let _ = together(calls)
    let found = received(answers)
    let answers =
      list.map(calls, fn(call) {
        list.key_find(found, call.id)
        |> result.unwrap(Failed(sending.unknown_text))
      })
    case list.contains(answers, Waiting) {
      True -> Error(Nil)
      False -> Ok(answers)
    }
  })
  |> result.map(list.flatten)
}

fn received(subject: process.Subject(a)) -> List(a) {
  case process.receive(subject, within: 0) {
    Ok(item) -> [item, ..received(subject)]
    Error(Nil) -> []
  }
}

fn save(
  run: Run,
  call: ToolCall,
  path: String,
  answers: List(Answer),
) -> ToolReport {
  let text = list.map(answers, line) |> string.concat
  let failed =
    list.count(answers, fn(answer) {
      case answer {
        Done(_) -> False
        Failed(_) | Waiting | Ready -> True
      }
    })
  let made =
    int.to_string(list.length(answers))
    <> " calls, "
    <> int.to_string(failed)
    <> " of them with an error or an unknown outcome."
  case agent_loop.write_sandbox_file(run, path, <<text:utf8>>) {
    Ok(Nil) ->
      agent_loop.returned(
        call.id,
        made
          <> " The answers are in "
          <> path
          <> ", which begins:\n"
          <> string.slice(text, 0, shown),
      )
    Error(problem) ->
      agent_loop.errored(
        call.id,
        made
          <> " The calls were made, so do not repeat those that change something. Their answers are not saved: "
          <> problem,
      )
  }
}

fn line(answer: Answer) -> String {
  let field = case answer {
    Done(content) -> #("answer", content)
    Failed(message) -> #("error", message)
    Waiting | Ready -> #("error", sending.unknown_text)
  }
  json.to_string(json.object([#(field.0, json.string(field.1))])) <> "\n"
}
