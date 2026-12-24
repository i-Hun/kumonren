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

pub fn tools() -> List(Tool) {
  catalog.tools()
}

pub fn run(sandbox: sandbox.Sandbox, call: ToolCall) -> ToolReport {
  case work(sandbox, call) {
    Ok(content) -> Returned(call.id, text.both_ends(content, report_limit))
    Error(message) -> Errored(call.id, text.both_ends(message, report_limit))
  }
}

fn work(sandbox: sandbox.Sandbox, call: ToolCall) -> Result(String, String) {
  use request <- result.try(domain.parse(call))
  let #(command, seconds) = commands.command(request, bytes: report_limit)
  use command <- result.try(case string.trim(command) {
    "" -> Error("the command is empty")
    _ -> fitting(noticed(request, command))
  })
  use output <- result.try(
    sandbox.run(command, seconds) |> result.map_error(failure),
  )
  replies.reply(request, output, seconds, report_limit)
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

/// The probe takes a moment.
const probe_seconds = 10

/// Whether no background process runs. A sandbox that does not run has none.
pub fn idle(
  run: fn(String, Int) -> Result(sandbox.Output, sandbox.Failure),
) -> Bool {
  case run(processes.probe(), probe_seconds) {
    Ok(output) -> !string.contains(output.text, processes.alive)
    Error(failure) -> failure == sandbox.NotRunning
  }
}

/// The command, or what to tell the model when a sandbox would not take it.
pub fn fitting(command: String) -> Result(String, String) {
  case string.code_unit_size(command) > command_limit {
    True ->
      Error("the arguments are too long for one call: work in smaller parts")
    False -> Ok(command)
  }
}

pub fn failure(failure: sandbox.Failure) -> String {
  case failure {
    sandbox.Unavailable -> tools.sandbox_unavailable_text
    sandbox.NotRunning -> "the sandbox is not running: the call did not run"
    sandbox.Refused(detail:) -> "the sandbox refused: " <> detail
  }
}
