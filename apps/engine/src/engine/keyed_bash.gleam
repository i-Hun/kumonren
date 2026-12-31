//// The producer can be sent once. Recovery sends only the journal's call ID.

import agent_loop.{
  type SandboxFailure, type SandboxOutput, type ToolCall, type ToolReport,
}
import engine/commands.{type Commands}
import engine/launcher.{type Launcher}
import engine/sandbox
import gleam/bool
import gleam/option.{type Option, None, Some}

/// Hooks may refuse or edit a call, but cannot change whether the durable
/// arguments name a keyed action. The journal keeps those original arguments.
pub fn after_hook(
  original: ToolCall,
  execute: fn(ToolCall) -> ToolReport,
  allowed: ToolCall,
) -> ToolReport {
  case
    original.name == "bash"
    && original.arguments != allowed.arguments
    && option.is_some(agent_loop.keyed_command(original))
    != option.is_some(agent_loop.keyed_command(allowed))
  {
    True ->
      agent_loop.errored(
        original.id,
        "error: a hook cannot change whether bash is keyed",
      )
    False -> execute(allowed)
  }
}

pub fn run_or(
  launcher: Launcher,
  door: Commands,
  prefix: String,
  call: ToolCall,
  otherwise: fn() -> ToolReport,
) -> ToolReport {
  case agent_loop.keyed_command(call) {
    None -> otherwise()
    Some(#("kumonren-get " <> body, seconds)) -> {
      let command = "kumonren-get " <> prefix <> body
      send(door, call.id, False, fn() {
        sandbox.start_if_needed(launcher, fn() {
          launcher.keyed(call.id, command, seconds)
        })
      })
    }
    Some(_) -> otherwise()
  }
}

pub fn resume(
  launcher: Launcher,
  door: Commands,
  call: ToolCall,
  already_open: Bool,
) -> List(ToolReport) {
  [send(door, call.id, already_open, fn() { launcher.resume_keyed(call.id) })]
}

fn send(
  door: Commands,
  id: String,
  already_open: Bool,
  ask: fn() -> Result(Option(SandboxOutput), SandboxFailure),
) -> ToolReport {
  use <- bool.lazy_guard(!commands.enter(door), fn() { agent_loop.aborted(id) })
  let report = case ask() {
    Ok(None) -> agent_loop.needs_human(id)
    Ok(Some(output)) -> agent_loop.keyed_report(id, output)
    Error(failure) ->
      agent_loop.errored(id, agent_loop.sandbox_failure_to_string(failure))
  }
  let unknown =
    agent_loop.sandbox_failure_to_string(agent_loop.sandbox_unavailable)
  case report == agent_loop.errored(id, unknown) {
    True -> Nil
    False -> {
      commands.leave(door)
      case already_open {
        True -> commands.leave(door)
        False -> Nil
      }
    }
  }
  report
}
