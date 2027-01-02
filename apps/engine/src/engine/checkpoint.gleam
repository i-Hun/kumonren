//// The files of a sandbox are saved before a call of a turn may change them, and
//// again during long work. The sandbox decides whether a checkpoint is due. Its
//// answer holds for a while, so the calls in between do not wait for it. A
//// checkpoint that cannot be taken is logged, noted in the sandbox for the person
//// and never holds back the call.

import agent_checkpoints as checkpoints
import agent_loop.{
  type SandboxFailure, type SandboxOutput, type ToolCall, type ToolReport,
}
import engine/call_files
import engine/commands.{type Commands}
import engine/files
import engine/hub_client.{type Turn}
import engine/script_calls
import engine/task_checkout
import ffi
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import logging

pub fn before(
  turn: Turn,
  door: Commands,
  run: fn(String, Int) -> Result(SandboxOutput, SandboxFailure),
  call: ToolCall,
  then: fn() -> ToolReport,
) -> ToolReport {
  case may_change(call.name) {
    True -> of_turn(turn, door, run)
    False -> Nil
  }
  then()
}

/// The checkpoint of the turn, for whatever may change the files.
pub fn of_turn(
  turn: Turn,
  door: Commands,
  run: fn(String, Int) -> Result(SandboxOutput, SandboxFailure),
) -> Nil {
  // A sandbox of one turn is removed, and its checkpoints would go with it.
  let kept = case turn.sandbox {
    Some(sandbox) ->
      case sandbox.home {
        hub_client.Kept | hub_client.TaskDisk -> True
        hub_client.OneTurn | hub_client.MainBusy -> False
      }
    None -> False
  }
  case kept && checkpoints.is_name(turn.id) && due(door) {
    True -> take(turn.id, door, run)
    False -> Nil
  }
}

fn due(door: Commands) -> Bool {
  case commands.last_saved(door) {
    None -> True
    Some(ms) -> ffi.monotonic_ms() - ms >= checkpoints.minutes * 60_000
  }
}

/// The other tools of the sandbox only read it, and the rest do not reach it.
fn may_change(name: String) -> Bool {
  let changing = [
    call_files.name,
    script_calls.name,
    task_checkout.name,
    files.get_file,
    "write",
    "edit",
    "bash",
    "process",
  ]
  list.contains(changing, name)
}

fn take(
  turn_id: String,
  door: Commands,
  run: fn(String, Int) -> Result(SandboxOutput, SandboxFailure),
) -> Nil {
  let problem = case run(checkpoints.take(turn_id), checkpoints.seconds) {
    Ok(output) -> {
      // The sandbox would not try again earlier, also after a failure.
      commands.saved(door, at: ffi.monotonic_ms())
      case output.exit_code {
        0 -> None
        code -> Some("exit " <> int.to_string(code))
      }
    }
    Error(failure) -> Some(string.inspect(failure))
  }
  case problem {
    None -> Nil
    Some(problem) ->
      logging.log(
        logging.Warning,
        "no checkpoint of turn " <> turn_id <> ": " <> problem,
      )
  }
}
