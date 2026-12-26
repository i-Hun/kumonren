//// Ported from oh-my-pi (MIT, © Mario Zechner, Can Bölük,
//// Stencil Labs, Inc.):
//// packages/coding-agent/src/tools/index.ts, commit 268d05b.
////
//// The base tools: read, search, write, edit, bash, process. Each call becomes one
//// command in the sandbox and one report.

import agent_loop/ports.{type ToolCall}
import agent_loop/sandbox_tools/catalog
import agent_loop/sandbox_tools/commands
import agent_loop/sandbox_tools/domain
import agent_loop/sandbox_tools/ports as sandbox
import agent_loop/sandbox_tools/processes
import agent_loop/sandbox_tools/replies
import agent_loop/sandbox_tools/text
import agent_loop/tools.{type Tool, type ToolReport, Errored, Returned}
import gleam/result
import gleam/string

/// Most bytes of one report.
pub const report_limit = 51_200

/// Longest command that a sandbox takes, in bytes.
const command_limit = 100_000

/// The base tools as the turn loop takes them.
pub fn tools() -> List(Tool) {
  catalog.tools()
}

/// Always gives a report: a refusal or a lost sandbox is a text for the model.
/// A long report loses its middle.
pub fn run(sandbox: sandbox.Sandbox, call: ToolCall) -> ToolReport {
  case work(sandbox, call) {
    Ok(content) -> Returned(call.id, text.both_ends(content, report_limit))
    Error(problem) -> {
      let message = problem_to_string(problem)
      Errored(call.id, text.both_ends(message, report_limit))
    }
  }
}

type Problem {
  InvalidCall(domain.InvalidCall)
  EmptyCommand
  NotSent(CommandTooLong)
  /// The sandbox gave no output.
  NoOutput(sandbox.Failure)
  NotDone(replies.Problem)
}

fn problem_to_string(problem: Problem) -> String {
  case problem {
    InvalidCall(invalid) -> domain.invalid_call_to_string(invalid)
    EmptyCommand -> "the command is empty"
    NotSent(too_long) -> too_long_to_string(too_long)
    NoOutput(failure) -> failure_to_string(failure)
    NotDone(problem) -> replies.problem_to_string(problem)
  }
}

fn work(sandbox: sandbox.Sandbox, call: ToolCall) -> Result(String, Problem) {
  use request <- result.try(domain.parse(call) |> result.map_error(InvalidCall))
  let #(command, seconds) = commands.command(request, bytes: report_limit)
  use command <- result.try(case string.trim(command) {
    "" -> Error(EmptyCommand)
    _ -> fitting(noticed(request, command)) |> result.map_error(NotSent)
  })
  use output <- result.try(
    sandbox.run(command, seconds) |> result.map_error(NoOutput),
  )
  replies.reply(request, output, seconds, report_limit)
  |> result.map_error(NotDone)
}

/// A command of the model first tells which processes a restart ended.
fn noticed(request: domain.Request, command: String) -> String {
  case request {
    domain.Bash(..) | domain.Start(..) -> processes.restart_notice() <> command
    domain.Read(..)
    | domain.Search(..)
    | domain.Write(..)
    | domain.Edit(..)
    | domain.Processes
    | domain.Output(..)
    | domain.Await(..)
    | domain.Kill(..) -> command
  }
}

/// Whether the call asks to start a background process.
pub fn starts_process(call: ToolCall) -> Bool {
  case domain.parse(call) {
    Ok(domain.Start(..)) -> True
    Ok(domain.Read(..))
    | Ok(domain.Search(..))
    | Ok(domain.Write(..))
    | Ok(domain.Edit(..))
    | Ok(domain.Bash(..))
    | Ok(domain.Processes)
    | Ok(domain.Output(..))
    | Ok(domain.Await(..))
    | Ok(domain.Kill(..))
    | Error(_) -> False
  }
}

/// The command was not sent, because a sandbox would refuse it.
pub type CommandTooLong {
  CommandTooLong(bytes: Int)
}

/// What to tell the model.
pub fn too_long_to_string(too_long: CommandTooLong) -> String {
  let CommandTooLong(bytes: _) = too_long
  "the arguments are too long for one call: work in smaller parts"
}

/// The command, unless a sandbox would not take it.
pub fn fitting(command: String) -> Result(String, CommandTooLong) {
  case string.code_unit_size(command) {
    bytes if bytes > command_limit -> Error(CommandTooLong(bytes:))
    _ -> Ok(command)
  }
}

/// What to tell the model. The text of `Unavailable` also tells the loop that
/// the outcome is unknown.
pub fn failure_to_string(failure: sandbox.Failure) -> String {
  case failure {
    sandbox.Unavailable -> tools.sandbox_unavailable_text
    sandbox.NotRunning -> "the sandbox is not running: the call did not run"
    sandbox.Refused(detail:) -> "the sandbox refused: " <> detail
  }
}
