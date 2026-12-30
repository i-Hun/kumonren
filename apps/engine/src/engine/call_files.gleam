//// The tool `call_tools`: calls of found tools out of a file of the sandbox, many
//// of them or one with long arguments. The answers go to another file, so
//// neither passes through the model. The hub asks the person once for the whole
//// list and keeps a record of every call, so the list may always be run again.

import agent_loop.{
  type SandboxFailure, type SandboxOutput, type ToolCall, type ToolReport,
  type TurnTool,
}
import engine/hub_client.{type Send, type Turn}
import engine/send_tool.{type Answer, Done, Failed, Ready, Showed, Waiting}
import engine/sending
import gleam/bit_array
import gleam/bool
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

/// Bytes of all answers of a file. They are kept in memory until the end.
const answers_limit = 20_000_000

/// How often running calls are looked at.
const poll_ms = 1000

/// Characters of the answers that the model sees at once, to learn their form.
const shown = 1000

const description =
  "Call found tools from a file: many calls, or one with long arguments, such as the contents of files. Write a script that makes the file, instead of writing the calls yourself. Each line of it is {\"tool\": ..., \"arguments\": {...}}. The answers go to another file, a line for each call in the same order: {\"answer\": \"...\"} or {\"error\": \"...\"}, where an answer is the text of the tool, often JSON itself, with \"left_out\": true if you may not see all of it. Keep both files in your home directory: /tmp may be empty after a person has answered. Up to 1000 calls. Several run at the same time unless you ask for the order of the file. If a person has to allow some of them, they see all of those first and answer once. When calls depend on each other, make a plan, so that the person answers once for all of it: a line may also have \"with\": {\"LINK\": \"1/web_url\"}, which puts the value at /web_url in the answer to line 1 wherever LINK stands in its arguments, and \"expect\": {\"/status\": \"success\"}, which ends the plan when its own answer says something else. Check before a change what may have moved since you read it, and after a change what came of it. A line that only reads may have \"while\": {\"/status\": [\"running\"]} and \"minutes\": 30: the call is made again each minute while its answer says one of these, without you, and \"expect\" counts after that. A plan runs in the order of the file. Write out in it whatever you can read before."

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
          #(
            "in_order",
            "boolean",
            "True: each call waits for the one before, and none follows an error, as for a commit and then its merge request.",
          ),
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
        Error(problem) -> agent_loop.errored(call.id, unread_to_string(problem))
        Ok(Asked(calls:, answers: path, in_order:)) -> {
          let batch = agent_loop.tool_call(id: call.id, name:, arguments: calls)
          case send_tool.request(send, turn, batch, whole: False) {
            Waiting -> agent_loop.needs_human(call.id)
            Done(content) | Showed(content, _) ->
              agent_loop.returned(call.id, content)
            Failed(message) -> agent_loop.errored(call.id, message)
            Ready(plan:) ->
              case make(send, turn, batch, in_order || plan) {
                Ok(lines) -> save(run, call, path, lines)
                Error(NeedsPerson) -> agent_loop.needs_human(call.id)
              }
          }
        }
      }
  }
}

type Asked {
  Asked(
    /// The text of the file.
    calls: String,
    /// Where the answers go.
    answers: String,
    in_order: Bool,
  )
}

/// Why there are no calls to make.
type Unread {
  InvalidArguments(json.DecodeError)
  /// The place of the file with the calls may be emptied.
  NotLasting(path: String)
  /// The place for the answers cannot be written, or the calls not be read.
  SandboxFile(agent_loop.FileProblem)
  NotText(path: String)
}

/// What to tell the model.
fn unread_to_string(problem: Unread) -> String {
  case problem {
    InvalidArguments(_) -> "error: invalid arguments"
    NotLasting(path:) ->
      path <> " may be gone after a person has answered. Use another place"
    SandboxFile(problem) ->
      agent_loop.file_problem_to_string(problem) |> perhaps_begun
    NotText(path:) -> perhaps_begun(path <> " is not UTF-8 text")
  }
}

fn read(run: Run, call: ToolCall) -> Result(Asked, Unread) {
  let arguments = {
    use calls <- decode.field("calls", decode.string)
    use answers <- decode.field("answers", decode.string)
    use in_order <- decode.optional_field("in_order", False, decode.bool)
    decode.success(#(calls, answers, in_order))
  }
  use #(calls, answers, in_order) <- result.try(
    json.parse(call.arguments, arguments)
    |> result.map_error(InvalidArguments),
  )
  // It is read again when the person has answered.
  use <- bool.guard(
    string.starts_with(calls, "/tmp/"),
    Error(NotLasting(path: calls)),
  )
  // Nothing is sent whose answer has no place. This comes before the reading, so
  // one file for both has no calls.
  use _ <- result.try(
    agent_loop.write_sandbox_file(run, answers, <<>>)
    |> result.map_error(SandboxFile),
  )
  use content <- result.try(
    agent_loop.read_sandbox_file(run, calls, file_limit)
    |> result.map_error(SandboxFile),
  )
  bit_array.to_string(content)
  |> result.map(Asked(_, answers:, in_order:))
  |> result.replace_error(NotText(path: calls))
}

/// The list comes here again after a break or an answer of a person, and then
/// the hub was not asked yet what it knows of its calls.
fn perhaps_begun(problem: String) -> String {
  case agent_loop.sandbox_outcome_unknown(problem) {
    // It says so itself, and is known by its text.
    True -> problem
    False ->
      problem
      <> ". If this list was interrupted before, some of its calls may have been made: check what happened before you make a new list"
  }
}

/// One line of the file with the answers.
type Line {
  /// The text of the tool, as the hub wrote it down.
  Answered(json: String)
  /// The tool failed, or the hub did not send the call.
  Refused(json: String)
  /// Nobody can tell whether the call was made.
  Unknown(json: String)
}

/// A call of the list needs a person after all: its tool began to ask a moment
/// ago.
type NeedsPerson {
  NeedsPerson
}

/// Makes the calls of the list.
fn make(
  send: Send,
  turn: Turn,
  batch: ToolCall,
  in_order: Bool,
) -> Result(List(Line), NeedsPerson) {
  let at_once = case in_order {
    True -> 1
    False -> at_once
  }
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
  |> list.try_fold([], fn(before, calls) {
    let skip = fn(why) {
      Ok(list.map(calls, fn(_) { Refused(error("not made: " <> why)) }))
    }
    let size = list.fold(before, 0, fn(sum, line) { sum + size(line) })
    let failed = list.any(before, fn(line) { !is_answered(line) })
    let made = case in_order && failed, size > answers_limit {
      True, _ -> skip("a call before it has an error or an unknown outcome")
      _, True -> skip("the answers before it have 20 MB already")
      False, False -> together(send, turn, calls)
    }
    made |> result.map(list.append(before, _))
  })
}

fn size(line: Line) -> Int {
  string.code_unit_size(line.json)
}

fn is_answered(line: Line) -> Bool {
  case line {
    Answered(_) -> True
    Refused(_) | Unknown(_) -> False
  }
}

fn together(
  send: Send,
  turn: Turn,
  calls: List(ToolCall),
) -> Result(List(Line), NeedsPerson) {
  let answers = process.new_subject()
  let make_one = fn(call: ToolCall) {
    let answer = send_tool.request(send, turn, call, whole: True)
    process.send(answers, #(call.id, answer))
    agent_loop.returned(call.id, "")
  }
  let _ =
    agent_loop.execute_in_processes(make_one, fn() { False }, poll_ms)(calls)
  let found = received(answers)
  list.try_map(calls, fn(call) {
    list.key_find(found, call.id)
    |> result.unwrap(Failed(send_tool.unknown_text))
    |> line
  })
}

/// A program must not take a refusal for what the tool said. The hub writes the
/// answer of a tool as JSON, and anything else as a plain text.
fn line(answer: Answer) -> Result(Line, NeedsPerson) {
  let from_tool = fn(text, field) {
    json.parse(text, decode.at([field], decode.string)) |> result.is_ok
  }
  case answer {
    Waiting -> Error(NeedsPerson)
    Ready(_) | Showed(..) -> Ok(Unknown(error(send_tool.unknown_text)))
    Failed(message) -> Ok(Unknown(error(message)))
    Done(content) ->
      case from_tool(content, "answer"), from_tool(content, "error") {
        True, _ -> Ok(Answered(content))
        _, True -> Ok(Refused(content))
        _, _ -> Ok(Refused(error(content)))
      }
  }
}

fn error(message: String) -> String {
  json.object([#("error", json.string(message))]) |> json.to_string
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
  lines: List(Line),
) -> ToolReport {
  let text = list.map(lines, fn(line) { line.json <> "\n" }) |> string.concat
  let count = fn(kind) { int.to_string(list.count(lines, kind)) }
  let is_unknown = fn(line) {
    case line {
      Unknown(_) -> True
      Answered(_) | Refused(_) -> False
    }
  }
  let is_refused = fn(line) {
    case line {
      Refused(_) -> True
      Answered(_) | Unknown(_) -> False
    }
  }
  let made =
    int.to_string(list.length(lines))
    <> " calls, "
    <> count(is_refused)
    <> " of them with an error, "
    <> count(is_unknown)
    <> " with an unknown outcome."
  // An unknown outcome stops the calls that follow, as after a single call.
  let report = case list.any(lines, is_unknown) {
    True -> agent_loop.errored
    False -> agent_loop.returned
  }
  case agent_loop.write_sandbox_file(run, path, <<text:utf8>>) {
    Ok(Nil) ->
      report(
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
          <> agent_loop.file_problem_to_string(problem),
      )
  }
}
