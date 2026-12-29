//// The files of a sandbox are saved before a call of a turn may change them.
//// The sandbox keeps one checkpoint for each turn, so this asks
//// before every such call or command and holds nothing itself. A checkpoint that cannot
//// be taken is logged and never holds back the call.

import agent_checkpoints as checkpoints
import agent_loop.{
  type SandboxFailure, type SandboxOutput, type ToolCall, type ToolReport,
}
import engine/call_files
import engine/files
import engine/hub_client.{type Turn}
import engine/script_calls
import engine/task_checkout
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import logging

pub fn before(
  turn: Turn,
  run: fn(String, Int) -> Result(SandboxOutput, SandboxFailure),
  call: ToolCall,
  then: fn() -> ToolReport,
) -> ToolReport {
  case may_change(call.name) {
    True -> of_turn(turn, run)
    False -> Nil
  }
  then()
}

/// The checkpoint of the turn, for whatever may change the files.
pub fn of_turn(
  turn: Turn,
  run: fn(String, Int) -> Result(SandboxOutput, SandboxFailure),
) -> Nil {
  // Checkpoints are of the disk of the person. A sandbox of one turn or of a
  // task is removed, and its checkpoints would go with it.
  let kept = case turn.sandbox {
    Some(sandbox) ->
      case sandbox.home {
        hub_client.Kept -> True
        hub_client.OneTurn | hub_client.MainBusy | hub_client.TaskDisk -> False
      }
    None -> False
  }
  case kept && checkpoints.is_name(turn.id) {
    True -> take(turn.id, run)
    False -> Nil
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
  run: fn(String, Int) -> Result(SandboxOutput, SandboxFailure),
) -> Nil {
  let problem = case run(checkpoints.take(turn_id), checkpoints.seconds) {
    Ok(output) ->
      case output.exit_code {
        0 -> None
        code -> Some("exit " <> int.to_string(code))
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
