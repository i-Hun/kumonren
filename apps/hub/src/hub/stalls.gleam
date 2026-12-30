//// The hub knows the limits of the tools it offers and where they leave
//// receipts. Nothing in a stall decision contacts a tool or an engine.

import agent_loop
import approvals
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import history
import hub/consultation
import hub/context
import hub/context_plan
import hub/gateway
import hub/image_generation_setting
import hub/reply
import hub/send_record
import hub/video_setting
import mcp_calls
import pog
import sessions
import storage
import turn_progress as progress
import wisp.{type Response}

/// The longest that a goal check or a trigger script runs.
pub const command_seconds = 300

/// The engine writes nothing in the journal meanwhile. Before the command it may
/// have to start the sandbox, for up to 90 seconds a try.
const outside_seconds = 600

/// The claim of this turn may name such a command.
pub fn outside(
  database: pog.Connection,
  id: String,
  runs: Bool,
  next: fn() -> Response,
) -> Response {
  let outcome = {
    use <- bool.guard(!runs, Ok(Nil))
    use tx <- storage.transaction(database, on_failure: fn(failure) { failure })
    progress.advance(tx, id, "starting", outside_seconds)
  }
  case outcome {
    Ok(Nil) -> next()
    Error(_) -> reply.problem("try_again", 503)
  }
}

/// Only a first write is progress. A replay cannot change the step or move
/// an already running command's deadline.
pub fn written(
  tx: pog.Connection,
  id: String,
  key: String,
  events: List(history.Event),
  batch: history.WriteResult,
) -> Result(Nil, history.Refusal) {
  use <- bool.guard(batch == history.Replayed, Ok(Nil))
  use #(step, until_us, local_us) <- result.try(current(tx, id, events))
  let unknown =
    list.any(events, fn(event) {
      case event {
        history.Said(history.ToolResult(content:, ..)) ->
          agent_loop.sandbox_outcome_unknown(content)
        history.Said(history.ModelReply(..))
        | history.Said(history.User(_))
        | history.Said(history.System(_))
        | history.Compacted(_)
        | history.CallStarted(_)
        | history.CallHeld(_) -> False
      }
    })
  // After an answer the check of a goal may run.
  let checks = case list.last(events) {
    Ok(history.Said(history.ModelReply(tool_calls:, ..))) -> tool_calls == []
    Ok(history.Said(history.ToolResult(..)))
    | Ok(history.Said(history.System(_)))
    | Ok(history.Said(history.User(_)))
    | Ok(history.Compacted(_))
    | Ok(history.CallStarted(_))
    | Ok(history.CallHeld(_))
    | Error(Nil) -> False
  }
  let outcome = {
    use Nil <- result.try(sessions.script_mailboxes.remember(
      tx,
      id,
      script_calls(events) |> list.map(agent_loop.script_mailbox_path(id, _)),
    ))
    use Nil <- result.try(progress.journal(
      tx,
      id,
      key,
      step,
      until_us,
      local_us,
      unknown,
    ))
    case checks {
      True -> progress.advance(tx, id, step, outside_seconds)
      False -> Ok(Nil)
    }
  }
  case outcome {
    Ok(Nil) -> Ok(Nil)
    Error(storage.Constraint("summary_key")) -> Error(history.RequestKeyReused)
    Error(storage.Constraint(_) as failure)
    | Error(storage.Unavailable as failure)
    | Error(storage.Defect(_) as failure) ->
      Error(context_plan.refusal(failure))
  }
}

/// Register from the assistant event, not a later dispatch or tool result.
fn script_calls(events: List(history.Event)) -> List(String) {
  use event <- list.flat_map(events)
  case event {
    history.Said(history.ModelReply(tool_calls:, ..)) -> {
      use call <- list.filter_map(tool_calls)
      case call.name {
        "run_script" -> Ok(call.id)
        _ -> Error(Nil)
      }
    }
    history.Said(history.System(_))
    | history.Said(history.User(_))
    | history.Said(history.ToolResult(..))
    | history.Compacted(_)
    | history.CallStarted(_)
    | history.CallHeld(_) -> []
  }
}

fn current(
  tx: pog.Connection,
  id: String,
  events: List(history.Event),
) -> Result(#(String, Int, Int), history.Refusal) {
  case list.last(events) {
    Ok(history.CallStarted(_))
    | Ok(history.CallHeld(_))
    | Ok(history.Said(history.ToolResult(..))) ->
      outstanding(tx, id, "tool_result")
    Ok(history.Compacted(_)) -> outstanding(tx, id, "context")
    Ok(history.Said(history.ModelReply(..))) -> Ok(#("answer", 0, 0))
    Ok(history.Said(history.System(_)))
    | Ok(history.Said(history.User(_)))
    | Error(Nil) -> Ok(#("input", 0, 0))
  }
}

fn outstanding(
  tx: pog.Connection,
  id: String,
  step: String,
) -> Result(#(String, Int, Int), history.Refusal) {
  use calls <- result.map(history.started_tools(tx, id))
  use longest, #(call, started_us) <- list.fold(calls, #(step, 0, 0))
  let #(name, seconds) = deadline(call)
  let until_us = started_us + seconds * 1_000_000
  // The hub retires each gateway window itself. Only another journal
  // entry can retire a command, even if it has a shorter deadline.
  let local = case name {
    "send" | "mcp" -> longest.2
    _ -> int.max(longest.2, until_us)
  }
  case until_us >= longest.1 {
    True -> #(name, until_us, local)
    False -> #(longest.0, longest.1, local)
  }
}

/// A browser sandbox may have to start before its step.
const browser_seconds = 180

/// Keep model-supplied names and arguments out of the audit log.
fn deadline(call: history.ToolCall) -> #(String, Int) {
  case
    agent_loop.sandbox_seconds(agent_loop.tool_call(
      call.id,
      call.name,
      call.arguments,
    ))
  {
    Ok(seconds) -> #(call.name, seconds)
    Error(_) ->
      case call.name {
        "send" -> #("send", gateway.timeout_ms / 1000)
        "call_tool" | "call_tools" -> #("mcp", context.mcp_timeout_ms / 1000)
        // Renewed after every returned call of the program.
        "run_script" -> #("mcp", send_record.script_seconds())
        "ask_agent" -> #("ask_agent", consultation.seconds)
        // The machine gets a second window after it accepts the proposal.
        "machine_command" -> #("machine_command", 240)
        "generate_image" as name -> #(
          name,
          image_generation_setting.timeout_ms / 1000,
        )
        "generate_video" as name -> #(name, video_setting.kept_ms / 1000)
        "browser_open" as name
        | "browser_read" as name
        | "browser_click" as name
        | "browser_type" as name
        | "browser_screenshot" as name
        | "browser_sign_in" as name -> #(name, browser_seconds)
        "watch_video" as name -> #(name, video_setting.analysis_ms / 1000)
        _ -> #("tool", 0)
      }
  }
}

/// Read outstanding dispatches only after locking the session and turn.
pub fn review(
  tx: pog.Connection,
  id: String,
) -> Result(progress.Safety, storage.Failure) {
  // A ToolResult can be an error written by the engine, or a summary of
  // many rows. Neither proves the hub saved each receiver's answer.
  use pending <- result.try(approvals.unconfirmed(tx, id))
  use <- bool.guard(pending, Ok(progress.OutcomeUnknown))
  use pending <- result.try(mcp_calls.unconfirmed(tx, id))
  use <- bool.guard(pending, Ok(progress.OutcomeUnknown))
  use calls <- result.try(
    history.started_tools(tx, id)
    |> result.map_error(fn(reason) {
      case reason == history.TryAgain {
        True -> storage.Unavailable
        False -> storage.Defect("unreadable tool journal")
      }
    }),
  )
  use safety, #(call, _) <- list.try_fold(calls, progress.Recorded)
  use <- bool.guard(safety == progress.OutcomeUnknown, Ok(safety))
  use held <- result.try(
    approvals.find_send(tx, id, call.id)
    |> result.map_error(fn(reason) {
      case reason == approvals.TryAgain {
        True -> storage.Unavailable
        False -> storage.Defect("unreadable send receipt")
      }
    }),
  )
  case held {
    Some(approvals.Send(_, Some(_))) -> Ok(progress.Recorded)
    Some(approvals.Send(_, None)) -> Ok(progress.OutcomeUnknown)
    None -> free_receipt(tx, id, call)
  }
}

fn free_receipt(
  tx: pog.Connection,
  id: String,
  call: history.ToolCall,
) -> Result(progress.Safety, storage.Failure) {
  let identity = case call.name {
    "call_tool" -> mcp_calls.read_call(call.arguments)
    _ -> Ok(#(call.name, call.arguments))
  }
  case identity {
    Error(_) -> Ok(progress.OutcomeUnknown)
    Ok(#(tool, arguments)) -> {
      use completed <- result.map(mcp_calls.completion(
        tx,
        id,
        call.id,
        tool,
        arguments,
      ))
      case completed {
        Some(True) -> progress.Recorded
        Some(False) -> progress.OutcomeUnknown
        None ->
          case call.name {
            // The hub cannot send before recording the dispatch. For a local
            // command there is no such guarantee; leave the decision to the user.
            "send" | "read" | "search" | "atlas.read" -> progress.Recorded
            _ -> progress.OutcomeUnknown
          }
      }
    }
  }
}
