//// Ported from oh-my-pi (MIT, © Mario Zechner, Can Bölük,
//// Stencil Labs, Inc.):
//// packages/coding-agent/src/tools/index.ts, commit 268d05b.
////
//// The base tools: read, search, write, edit, bash, process. An edit miss
//// may also read a bounded preview. Each call gives one report.

import agent_loop/ports.{type ToolCall}
import agent_loop/sandbox_tools/catalog
import agent_loop/sandbox_tools/commands
import agent_loop/sandbox_tools/diagnostics
import agent_loop/sandbox_tools/domain
import agent_loop/sandbox_tools/fragments
import agent_loop/sandbox_tools/ports as sandbox
import agent_loop/sandbox_tools/processes
import agent_loop/sandbox_tools/replies
import agent_loop/text
import agent_loop/tools.{type Tool, type ToolReport, Errored, Returned}
import gleam/bool
import gleam/int
import gleam/result
import gleam/string

/// The base tools as the turn loop takes them.
pub fn tools() -> List(Tool) {
  catalog.tools()
}

pub fn seconds(call: ToolCall) -> Result(Int, domain.InvalidCall) {
  use request <- result.map(domain.parse(call))
  commands.seconds(request) + diagnostics.seconds(request)
}

/// Always gives a report: a refusal or a lost sandbox is a text for the model.
/// A long report loses its middle.
pub fn run(sandbox: sandbox.Sandbox, call: ToolCall) -> ToolReport {
  run_in(sandbox, call, "")
}

pub fn run_in(
  sandbox: sandbox.Sandbox,
  call: ToolCall,
  prefix: String,
) -> ToolReport {
  case work(sandbox, call, prefix) {
    Ok(content) -> Returned(call.id, text.both_ends(content, text.report_limit))
    Error(problem) -> {
      let message = problem_to_string(problem)
      Errored(call.id, text.both_ends(message, text.report_limit))
    }
  }
}

type Problem {
  InvalidCall(domain.InvalidCall)
  NoStatus
  NotSent(CommandTooLong)
  /// The sandbox gave no output.
  NoOutput(sandbox.Failure)
  NotDone(replies.Problem, hints: String)
}

fn problem_to_string(problem: Problem) -> String {
  case problem {
    InvalidCall(invalid) -> domain.invalid_call_to_string(invalid)
    NoStatus -> "no HTTP status from the launcher"
    NotSent(too_long) -> too_long_to_string(too_long)
    NoOutput(failure) -> failure_to_string(failure)
    NotDone(problem, hints) -> replies.problem_to_string(problem) <> hints
  }
}

fn work(
  home: sandbox.Sandbox,
  call: ToolCall,
  prefix: String,
) -> Result(String, Problem) {
  use request <- result.try(domain.parse(call) |> result.map_error(InvalidCall))
  let sandbox = case request {
    domain.Read(..) | domain.Search(..) | domain.Write(..) | domain.Edit(..) ->
      sandbox.Sandbox(run: fn(command, seconds) {
        home.run(prefix <> command, seconds)
      })
    domain.Bash(..)
    | domain.Start(..)
    | domain.Processes
    | domain.Output(..)
    | domain.Await(..)
    | domain.Kill(..) -> home
  }
  let file = diagnostics.baseline(sandbox, request)
  use #(printed, seconds, keyed) <- result.try(send(
    sandbox,
    request,
    text.report_limit,
    prefix,
  ))
  use <- bool.lazy_guard(keyed, fn() { status(printed) })
  let reply = replies.reply(request, printed, seconds, text.report_limit)
  use problem <- result.map_error(
    result.map(reply, diagnostics.after(sandbox, file, _)),
  )
  case problem {
    replies.OldTextNotFound(path, old) ->
      case call {
        ports.ToolCall(..) ->
          case preview(sandbox, path, old) {
            Ok(hints) -> NotDone(problem, hints)
            Error(unknown) -> unknown
          }
        ports.WithoutRead(..) -> NotDone(problem, "")
      }
    replies.BashStopped(..)
    | replies.Stopped(_)
    | replies.NotText(_)
    | replies.NoFile(_)
    | replies.EndsBefore(_)
    | replies.OldTextNotUnique(_)
    | replies.NoEditAnswer(_)
    | replies.TooManyProcesses
    | replies.NoProcess(_)
    | replies.CommandFailed(..) -> NotDone(problem, "")
  }
}

/// A known failure adds no hints. A lost reply must survive a restart:
/// the preview command may still need to be stopped.
fn preview(
  sandbox: sandbox.Sandbox,
  path: String,
  old: String,
) -> Result(String, Problem) {
  let request = domain.Read(path, offset: 1, limit: 512)
  let bytes = 16_384
  case send(sandbox, request, bytes, "") {
    Ok(#(sandbox.Output(extent: sandbox.Whole, ..) as output, seconds, _)) ->
      case replies.reply(request, output, seconds, bytes) {
        Ok(numbered) -> Ok(fragments.closest(old, numbered))
        Error(_) -> Ok("")
      }
    Error(NoOutput(sandbox.Unavailable) as unknown) -> Error(unknown)
    Ok(#(sandbox.Output(extent: sandbox.Cut, ..), _, _))
    | Error(NoStatus)
    | Error(NoOutput(sandbox.NotRunning))
    | Error(NoOutput(sandbox.Refused(_)))
    | Error(NotSent(_))
    | Error(InvalidCall(_))
    | Error(NotDone(..)) -> Ok("")
  }
}

fn send(
  sandbox: sandbox.Sandbox,
  request: domain.Request,
  bytes: Int,
  prefix: String,
) -> Result(#(sandbox.Output, Int, Bool), Problem) {
  let #(script, keyed) = case request {
    domain.Start(command:) -> #(
      processes.restart_notice() <> commands.start(command, prefix),
      False,
    )
    domain.Bash(command:, ..) ->
      case string.starts_with(command, domain.keyed_prefix) {
        True -> #(command, True)
        False -> #(processes.restart_notice() <> prefix <> command, False)
      }
    domain.Read(..)
    | domain.Search(..)
    | domain.Write(..)
    | domain.Edit(..)
    | domain.Processes
    | domain.Output(..)
    | domain.Await(..)
    | domain.Kill(..) -> #(commands.command(request, bytes:), False)
  }
  use script <- result.try(fitting(script) |> result.map_error(NotSent))
  let seconds = commands.seconds(request)
  use output <- result.try(
    sandbox.run(script, seconds) |> result.map_error(NoOutput),
  )
  Ok(#(output, seconds, keyed))
}

/// Do not pass ordinary command output through from an older launcher.
fn status(output: sandbox.Output) -> Result(String, Problem) {
  use <- bool.guard(
    output.exit_code != 0
      || output.ending != sandbox.Exited
      || output.extent != sandbox.Whole
      || string.code_unit_size(output.text) != 3,
    Error(NoStatus),
  )
  case int.parse(output.text) {
    Ok(code) if code >= 200 && code <= 599 -> Ok(output.text)
    Ok(_) | Error(_) -> Error(NoStatus)
  }
}

/// The keyed launcher returns only a status, and invalid output leaves the
/// result uncertain. A refusal is reported separately by the transport.
pub fn keyed_report(id: String, output: sandbox.Output) -> ToolReport {
  case status(output) {
    Ok(code) -> Returned(id, code)
    Error(_) -> Errored(id, tools.sandbox_unavailable_text)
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
    bytes if bytes > domain.command_limit -> Error(CommandTooLong(bytes:))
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
