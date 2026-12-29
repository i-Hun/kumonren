//// The tool `run_script`: a Python program in the sandbox that calls tools of
//// servers, with loops and conditions between the calls. Only what it prints
//// reaches the model.
////
//// The program has no connection to the hub. When it asks for a call that has
//// no answer yet, it writes the request down and ends; the engine makes the
//// call like any other and runs the program from its start again, which now
//// reads the answer. So a wait for a person or a restart of the engine needs no
//// running program: an answer stays in a file of the program, and the hub keeps
//// each call it made under its number.

import agent_loop.{
  type SandboxFailure, type SandboxOutput, type ToolCall, type ToolReport,
  type TurnTool,
}
import engine/call_files
import engine/hub_client.{type Send, type Turn}
import engine/script_runner
import engine/sending.{Done, Failed, Ready, Showed, Waiting}
import engine/tools
import gleam/bit_array
import gleam/bool
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub const name = "run_script"

/// Calls of one program. Each runs the program once more.
pub const calls_limit = 100

/// Bytes of all answers of a program.
const answers_limit = 20_000_000

/// Bytes of one request, as of a file of `call_tools`.
const request_limit = 1_000_000

/// Seconds of one run of the program, without the calls.
const seconds = 300

/// Characters of the output that the model gets.
const shown = 30_000

/// How the hub begins to refuse a number that stands for another call.
const reused = "not sent: this call was made before with other arguments"

const description =
  "Run a Python 3 program in the sandbox that calls found tools, with loops and conditions between the calls. Use it to go through many items, to choose the next call from an answer or to filter large answers: you get only what the program prints. call_tool(\"server/tool\", {...}) returns the text of the tool, often JSON itself, and raises ToolError when the tool fails or the call is not allowed; .left_out of the result is True if it is not all of the answer. Find and describe the tools first. A person who has to allow a call is asked for each such call; for many calls that are known in advance use call_tools, which asks once. After each call the program runs again from its start and gets the earlier answers without calling again, so it has to make the same calls in the same order each time: no random values or clock in the arguments, and no writing of files that changes what it does. Everything before a call runs again, so change nothing outside the program except through call_tool: a request of its own that writes would be sent each time. Up to 100 calls, one at a time."

/// Offered where `call_tools` is, to an agent with a sandbox.
pub fn offered(turn: Turn) -> List(TurnTool) {
  case list.contains(turn.tools, call_files.name) {
    True -> [
      agent_loop.recorded_tool(
        name,
        description,
        sending.object([#("script", "string", "The Python program.")]),
      ),
    ]
    False -> []
  }
}

type Run =
  fn(String, Int) -> Result(SandboxOutput, SandboxFailure)

/// Why the program was not run to its end.
type Halt {
  /// A call needs a person.
  NeedsPerson
  Stopped(why: String)
  /// Nobody can tell whether a call was made.
  Unknown(why: String)
}

type Program {
  Program(
    send: Send,
    turn: Turn,
    run: Run,
    call: ToolCall,
    /// Of its files in the sandbox, from the home directory.
    directory: String,
  )
}

/// Runs a call of `run_script`, and leaves any other to the agent.
pub fn run_or(
  send: Send,
  turn: Turn,
  run: Run,
  call: ToolCall,
  otherwise: fn() -> ToolReport,
) -> ToolReport {
  use <- bool.lazy_guard(call.name != name, otherwise)
  let arguments = decode.at(["script"], decode.string)
  case json.parse(call.arguments, arguments) {
    // The loop offers the tool only where the claim lists it.
    Error(_) -> agent_loop.errored(call.id, "error: invalid arguments")
    Ok(script) -> {
      let directory =
        ".kumonren/scripts/" <> tools.digest(turn.id <> "/" <> call.id)
      let program = Program(send:, turn:, run:, call:, directory:)
      let prepared = {
        use _ <- result.try(write(program, "run.py", script_runner.source))
        write(program, "script.py", script)
      }
      case prepared {
        Error(halt) -> report(program, 0, halt)
        Ok(Nil) -> go_on(program, 0, 0)
      }
    }
  }
}

/// `made` calls have their answers in the files of the program.
fn go_on(program: Program, made: Int, bytes: Int) -> ToolReport {
  case step(program, made) {
    Error(halt) -> report(program, made, halt)
    Ok(Ended(output)) -> finished(program, made, output)
    Ok(Asks(request)) -> {
      let number = made + 1
      let answered = case number > calls_limit, kept(program, number, request) {
        True, _ ->
          Error(Stopped(
            "a program may make " <> int.to_string(calls_limit) <> " calls",
          ))
        False, Some(size) -> Ok(bytes + size)
        False, None -> make(program, number, request, bytes)
      }
      case answered {
        Error(halt) -> report(program, made, halt)
        Ok(bytes) -> go_on(program, number, bytes)
      }
    }
  }
}

type Step {
  Ended(SandboxOutput)
  Asks(request: String)
}

fn step(program: Program, made: Int) -> Result(Step, Halt) {
  use _ <- result.try(write(program, "request.json", ""))
  let command =
    "PYTHONHASHSEED=0 python3 '"
    <> program.directory
    <> "/run.py' '"
    <> program.directory
    <> "' "
    <> int.to_string(made)
  use output <- result.try(
    program.run(command, seconds)
    |> result.map_error(fn(_) { Stopped("the sandbox did not run the program") }),
  )
  use request <- result.try(
    agent_loop.read_sandbox_file(
      program.run,
      program.directory <> "/request.json",
      request_limit,
    )
    |> result.map_error(file_problem),
  )
  case bit_array.to_string(request) {
    Ok("") -> Ok(Ended(output))
    Ok(request) -> Ok(Asks(request))
    Error(Nil) -> Error(Stopped("a request of the program is not UTF-8 text"))
  }
}

/// The size of the answer that an earlier run got for this request. It is used
/// again: the hub does not record every refusal, so the same call asked twice
/// could succeed and lead the program another way. In a new sandbox the files
/// are gone and the hub answers from its records. The sandbox compares and prints
/// only the size: the answer is not needed here.
fn kept(program: Program, number: Int, request: String) -> Option(Int) {
  let path = program.directory <> "/" <> int.to_string(number) <> ".json"
  let head = head(request)
  let size = string.code_unit_size(head)
  let command =
    "[ -f '"
    <> path
    <> "' ] && [ \"$(head -c "
    <> int.to_string(size)
    <> " '"
    <> path
    <> "' | sha256sum)\" = '"
    <> string.lowercase(tools.sha256(head))
    <> "  -' ] && wc -c < '"
    <> path
    <> "'"
  case program.run(command, 60) {
    Ok(output) if output.exit_code == 0 ->
      case int.parse(string.trim(output.text)) {
        Ok(bytes) if bytes > size && bytes <= answers_limit * 2 ->
          Some(bytes - size - 1)
        Ok(_) | Error(Nil) -> None
      }
    Ok(_) | Error(_) -> None
  }
}

/// How the file of a call begins; its answer and a brace follow.
fn head(request: String) -> String {
  "{\"request\":" <> json.to_string(json.string(request)) <> ",\"reply\":"
}

/// Makes one call and puts its answer where the next run finds it. Gives the
/// bytes of all answers so far.
fn make(
  program: Program,
  number: Int,
  request: String,
  bytes: Int,
) -> Result(Int, Halt) {
  let call =
    agent_loop.tool_call(
      id: program.call.id <> "/" <> int.to_string(number),
      name: "call_tool",
      arguments: request,
    )
  use reply <- result.try(
    case sending.request(program.send, program.turn, call, whole: True) {
      Waiting -> Error(NeedsPerson)
      Ready(_) -> Error(Unknown(sending.unknown_text))
      Failed(message) ->
        // The hub refused: nothing was sent.
        case string.starts_with(message, "error: ") {
          True -> Error(Stopped(message))
          False -> Error(Unknown(message))
        }
      // A program gets the words of a screenshot, never the image.
      Done(content) | Showed(content:, image: _) ->
        case string.starts_with(content, reused) {
          True -> Error(Stopped(content))
          False -> Ok(reply(content))
        }
    },
  )
  let bytes = bytes + string.code_unit_size(reply)
  use <- bool.guard(
    bytes > answers_limit,
    Error(Stopped(
      "the answers of the program have more than 20 MB; call "
      <> int.to_string(number)
      <> " was made",
    )),
  )
  let file = head(request) <> reply <> "}"
  use _ <- result.map(write(program, int.to_string(number) <> ".json", file))
  bytes
}

/// The hub writes the answer of a tool as JSON, and anything else as a plain
/// text, which the program must not take for what the tool said.
fn reply(content: String) -> String {
  let has = fn(field) {
    json.parse(content, decode.at([field], decode.string)) |> result.is_ok
  }
  case has("answer") || has("error") {
    True -> content
    False -> json.object([#("error", json.string(content))]) |> json.to_string
  }
}

fn write(program: Program, file: String, text: String) -> Result(Nil, Halt) {
  agent_loop.write_sandbox_file(program.run, program.directory <> "/" <> file, <<
    text:utf8,
  >>)
  |> result.map_error(file_problem)
}

fn file_problem(problem: agent_loop.FileProblem) -> Halt {
  Stopped(agent_loop.file_problem_to_string(problem))
}

/// The files hold whole answers of tools, and a program that is over needs none.
fn clear(program: Program) -> Nil {
  let _ = program.run("rm -rf -- '" <> program.directory <> "'", 30)
  Nil
}

fn finished(program: Program, made: Int, output: SandboxOutput) -> ToolReport {
  clear(program)
  let cut =
    string.length(output.text) > shown || output.extent != agent_loop.whole
  let printed = case cut {
    True ->
      string.slice(output.text, 0, shown)
      <> "\n[not all output is shown: print less]"
    False -> output.text
  }
  let text = printed <> "\n[" <> calls(made) <> "]"
  case output.exit_code == 0 && output.ending == agent_loop.exited {
    True -> agent_loop.returned(program.call.id, text)
    False ->
      agent_loop.errored(
        program.call.id,
        text
          <> "\n[exit code "
          <> int.to_string(output.exit_code)
          <> "]"
          <> why_it_ended(output)
          <> may_have_changed(made),
      )
  }
}

fn why_it_ended(output: SandboxOutput) -> String {
  case output.ending == agent_loop.exited {
    True -> ""
    False ->
      "\n[the program ran for more than "
      <> int.to_string(seconds)
      <> " seconds]"
  }
}

fn report(program: Program, made: Int, halt: Halt) -> ToolReport {
  case halt {
    // Its files stay: the program goes on from them after the answer.
    NeedsPerson -> agent_loop.needs_human(program.call.id)
    Stopped(why) -> {
      clear(program)
      agent_loop.errored(
        program.call.id,
        "stopped: "
          <> why
          <> "\n["
          <> calls(made)
          <> "]"
          <> may_have_changed(made),
      )
    }
    Unknown(why) -> {
      clear(program)
      agent_loop.errored(
        program.call.id,
        why
          <> "\n[the program stopped at call "
          <> int.to_string(made + 1)
          <> "; "
          <> int.to_string(made)
          <> " before it]",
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

/// A program comes here again after a break or an answer of a person, and may
/// then fail before the hub was asked what it knows of its calls.
fn may_have_changed(made: Int) -> String {
  case made {
    0 ->
      " If this program was interrupted before, some of its calls may have been made: check what happened before you run it again."
    _ -> " The calls were made, so do not repeat those that change something."
  }
}
