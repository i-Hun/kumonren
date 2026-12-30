//// A sandbox program asks for one call at a time. Only the engine contacts
//// the hub, by the ordinary tool route and with a stable child call ID.

import agent_loop.{
  type SandboxOutput, type ToolCall, type ToolReport, type TurnTool,
}
import engine/call_files
import engine/commands.{type Commands}
import engine/hub_client.{type Send, type Turn}
import engine/launcher.{type Launcher}
import engine/sandbox
import engine/script_mailbox.{
  type Cursor, type Mailbox, type Problem, InFlight, Waiting,
}
import engine/send_tool
import engine/sending
import engine/tools
import ffi
import gleam/bool
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string

pub const name = "run_script"

pub const cleanup_pending = "\n[the program may still be running in the sandbox]"

const shown = 30_000

const reused = "not sent: this call was made before with other arguments"

const description =
  "Run one Python 3 program in the sandbox. It keeps its variables, files and place in the code across tool calls and approval waits. call_tool(\"server/tool\", {...}) returns the tool's text (often JSON), with .left_out if incomplete, or raises ToolError on a refusal. Find and describe the tools first. Calls are checked one at a time and each may require approval. For known calls that can be approved together use call_tools. Only the program's output is shown, not individual answers. If the program or an in-flight answer is lost, it stops without replay; earlier effects are not undone."

pub fn offered(turn: Turn) -> List(TurnTool) {
  case list.contains(turn.tools, call_files.name) {
    True -> [
      agent_loop.exclusive_tool(
        name,
        description,
        sending.object([#("script", "string", "The Python program.")]),
      ),
    ]
    False -> []
  }
}

type Program {
  Program(send: Send, turn: Turn, box: Mailbox, id: String)
}

type Outcome {
  Finished(made: Int, output: SandboxOutput)
  NeedsPerson
  Stopped(made: Int, why: String)
  Unknown(made: Int, why: String)
}

/// Only the first dispatch enters this path and starts a program.
pub fn run_or(
  send: Send,
  turn: Turn,
  launcher: Launcher,
  door: Commands,
  prefix: String,
  call: ToolCall,
  otherwise: fn() -> ToolReport,
) -> ToolReport {
  use <- bool.lazy_guard(call.name != name, otherwise)
  case json.parse(call.arguments, decode.at(["script"], decode.string)) {
    Error(_) -> agent_loop.errored(call.id, "error: invalid arguments")
    Ok(script) -> {
      use <- bool.lazy_guard(!commands.enter(door), fn() {
        agent_loop.aborted(call.id)
      })
      let box = mailbox(turn, launcher, door, call.id)
      let program = Program(send:, turn:, box:, id: call.id)
      let initial = fn(command, seconds) {
        sandbox.run(launcher, door, command, seconds)
      }
      let outcome = case script_mailbox.start(box, initial, script, prefix) {
        Ok(Nil) -> proceed(program, script_mailbox.opening)
        Error(problem) -> stopped(0, problem)
      }
      report(program, door, outcome)
    }
  }
}

/// The journal already counts this program, even if its last entry was Held.
/// Looking it up never creates a mailbox or starts a Python process.
pub fn resume(
  send: Send,
  turn: Turn,
  launcher: Launcher,
  door: Commands,
  call: ToolCall,
) -> List(ToolReport) {
  let box = mailbox(turn, launcher, door, call.id)
  let program = Program(send:, turn:, box:, id: call.id)
  let outcome = case script_mailbox.attach(box) {
    Ok(cursor) -> recover(program, cursor)
    Error(problem) -> stopped(0, problem)
  }
  [report(program, door, outcome)]
}

/// A changed tool grant can close the program but cannot run any of its calls.
pub fn discard(
  turn: Turn,
  launcher: Launcher,
  door: Commands,
  id: String,
) -> Nil {
  let _ = clear(mailbox(turn, launcher, door, id), door)
  Nil
}

fn mailbox(
  turn: Turn,
  launcher: Launcher,
  door: Commands,
  id: String,
) -> Mailbox {
  script_mailbox.Mailbox(
    directory: agent_loop.script_mailbox_path(turn.id, id),
    run: fn(command, seconds) { sandbox.send(launcher, door, command, seconds) },
  )
}

fn recover(program: Program, cursor: Cursor) -> Outcome {
  case cursor.phase {
    InFlight(hash) ->
      case script_mailbox.published(program.box, cursor, hash) {
        Ok(Some(next)) -> proceed(program, next)
        Ok(None) ->
          Unknown(
            cursor.number - 1,
            "the engine was interrupted while the call was in flight",
          )
        Error(problem) -> Unknown(cursor.number - 1, problem_text(problem))
      }
    script_mailbox.Ready | Waiting(_) -> proceed(program, cursor)
  }
}

fn proceed(program: Program, cursor: Cursor) -> Outcome {
  // The worker has its own computation timer. This also bounds polling if it
  // cannot end normally. Neither timer spans a wait for the hub or a person.
  let until = ffi.monotonic_ms() + { script_mailbox.seconds + 3 } * 1000
  await(program, cursor, until)
}

fn await(program: Program, cursor: Cursor, until: Int) -> Outcome {
  let made = cursor.number - 1
  case script_mailbox.poll(program.box, cursor.number) {
    Ok(script_mailbox.Pending) ->
      case ffi.monotonic_ms() < until {
        True -> await(program, cursor, until)
        False ->
          Stopped(
            made,
            "the program ran for more than "
              <> int.to_string(script_mailbox.seconds)
              <> " seconds",
          )
      }
    Ok(script_mailbox.Ended(output)) -> Finished(made, output)
    Ok(script_mailbox.Request(request)) ->
      dispatch(program, cursor, made, request)
    Error(problem) -> stopped(made, problem)
  }
}

fn dispatch(
  program: Program,
  cursor: Cursor,
  made: Int,
  request: String,
) -> Outcome {
  let request_object = {
    use _ <- decode.field("tool", decode.string)
    use _ <- decode.field(
      "arguments",
      decode.dict(decode.string, decode.dynamic),
    )
    decode.success(Nil)
  }
  use <- bool.guard(
    cursor.number > script_mailbox.calls_limit,
    Stopped(
      made,
      "a program may make "
        <> int.to_string(script_mailbox.calls_limit)
        <> " calls",
    ),
  )
  use <- bool.guard(
    string.code_unit_size(request) > script_mailbox.request_limit,
    stopped(made, script_mailbox.BigRequest),
  )
  let hash = string.lowercase(tools.sha256(request))
  let matches = case cursor.phase {
    script_mailbox.Ready -> True
    Waiting(expected) -> expected == hash
    InFlight(_) -> False
  }
  case matches, json.parse(request, request_object) {
    True, Ok(Nil) ->
      case script_mailbox.flight(program.box, cursor, hash) {
        Ok(flight) -> send_child(program, flight, made, hash, request)
        Error(problem) -> stopped(made, problem)
      }
    _, _ ->
      Stopped(made, "the program's request is invalid or changed while waiting")
  }
}

fn send_child(
  program: Program,
  cursor: Cursor,
  made: Int,
  hash: String,
  request: String,
) -> Outcome {
  let call =
    agent_loop.tool_call(
      id: program.id <> "/" <> int.to_string(cursor.number),
      name: "call_tool",
      arguments: request,
    )
  case send_tool.script_request(program.send, program.turn, call) {
    send_tool.Waiting ->
      case script_mailbox.waiting(program.box, cursor, hash) {
        Ok(Nil) -> NeedsPerson
        Error(problem) -> stopped(made, problem)
      }
    send_tool.Ready(_) ->
      Unknown(made, "the hub did not give a result for the call")
    send_tool.Failed(message) ->
      case string.starts_with(message, "error: ") {
        True -> Stopped(made, message)
        False -> Unknown(made, message)
      }
    send_tool.Done(content) | send_tool.Showed(content:, image: _) ->
      case string.starts_with(content, reused) {
        True -> Stopped(made, content)
        False -> publish(program, cursor, hash, reply(content))
      }
  }
}

fn publish(
  program: Program,
  cursor: Cursor,
  hash: String,
  reply: String,
) -> Outcome {
  let made = cursor.number
  use <- bool.guard(
    cursor.bytes + string.code_unit_size(reply) > script_mailbox.answers_limit,
    Stopped(made, "the answers of the program have more than 20 MB"),
  )
  case script_mailbox.answer(program.box, cursor, hash, reply) {
    Ok(next) -> proceed(program, next)
    Error(problem) ->
      Stopped(
        made,
        "the call finished but its answer could not be published: "
          <> problem_text(problem),
      )
  }
}

/// Give the program the tool's own result (including left_out), not an image
/// or a non-tool refusal from the hub.
fn reply(content: String) -> String {
  let has = fn(field) {
    json.parse(content, decode.at([field], decode.string)) |> result.is_ok
  }
  case has("answer") || has("error") {
    True -> content
    False -> json.object([#("error", json.string(content))]) |> json.to_string
  }
}

fn stopped(made: Int, problem: Problem) -> Outcome {
  Stopped(made, problem_text(problem))
}

fn problem_text(problem: Problem) -> String {
  case problem {
    script_mailbox.Lost -> "the program was lost; it was not replayed"
    script_mailbox.Unavailable ->
      "the sandbox did not confirm the program's state"
    script_mailbox.Invalid -> "the program mailbox is invalid"
    script_mailbox.BigRequest ->
      "a program request has more than "
      <> int.to_string(script_mailbox.request_limit)
      <> " bytes"
    script_mailbox.File(problem) -> agent_loop.file_problem_to_string(problem)
  }
}

fn clear(box: Mailbox, door: Commands) -> Bool {
  case script_mailbox.clear(box) {
    Ok(Nil) -> {
      commands.leave(door)
      True
    }
    Error(_) -> False
  }
}

fn report(program: Program, door: Commands, outcome: Outcome) -> ToolReport {
  case outcome {
    NeedsPerson -> agent_loop.needs_human(program.id)
    Finished(made, output) -> {
      let #(success, text) = finished(made, output)
      completed(program, door, success, text)
    }
    Stopped(made, why) ->
      completed(
        program,
        door,
        False,
        "stopped: " <> why <> "\n[" <> calls(made) <> "]" <> effects,
      )
    Unknown(made, why) ->
      completed(
        program,
        door,
        False,
        "the call outcome is unknown: "
          <> why
          <> "\n[the program stopped at call "
          <> int.to_string(made + 1)
          <> "; "
          <> int.to_string(made)
          <> " before it]"
          <> effects,
      )
  }
}

fn completed(
  program: Program,
  door: Commands,
  success: Bool,
  text: String,
) -> ToolReport {
  case clear(program.box, door), success {
    True, True -> agent_loop.returned(program.id, text)
    True, False -> agent_loop.errored(program.id, text)
    False, _ -> agent_loop.errored(program.id, text <> cleanup_pending)
  }
}

fn finished(made: Int, output: SandboxOutput) -> #(Bool, String) {
  let cut =
    string.length(output.text) > shown || output.extent != agent_loop.whole
  let printed = case cut {
    True ->
      string.slice(output.text, 0, shown)
      <> "\n[not all output is shown: print less]"
    False -> output.text
  }
  let text = printed <> "\n[" <> calls(made) <> "]"
  case output.exit_code, output.ending {
    0, ending if ending == agent_loop.exited -> #(True, text)
    code, ending -> {
      let why = case ending == agent_loop.timed_out {
        True ->
          "\n[the program ran for more than "
          <> int.to_string(script_mailbox.seconds)
          <> " seconds]"
        False -> ""
      }
      #(
        False,
        text <> "\n[exit code " <> int.to_string(code) <> "]" <> why <> effects,
      )
    }
  }
}

fn calls(made: Int) -> String {
  case made {
    1 -> "1 tool call"
    _ -> int.to_string(made) <> " tool calls"
  }
}

const effects =
  " Earlier calls may have had effects; check what happened before starting a new program."
