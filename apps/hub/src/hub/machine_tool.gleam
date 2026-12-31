//// One foreground proposal. The engine cannot choose a machine, create an
//// unjournalled call or cause a second delivery by changing its HTTP key.

import gleam/bool
import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import history
import hub/answer
import hub/context.{type Context}
import hub/held_call.{type Call}
import hub/personal_tools
import hub/reply
import hub/send_reply
import hub/turn_access
import session_machines as machines
import sessions
import storage
import wisp.{type Response}

pub fn run(context: Context, call: Call, denied: fn() -> Response) -> Response {
  let grant = call.grant
  use right <- turn_access.require_claim(context, grant)
  use <- bool.lazy_guard(right.team != None, denied)
  case
    personal_tools.interactive(
      context,
      grant.session_id,
      grant.turn_id,
      grant.written_agent != None,
    )
  {
    Error(_) -> reply.problem("try_again", 503)
    Ok(False) -> denied()
    Ok(True) ->
      case answer.single_string(call.arguments, "command") {
        Error(_) -> reply.problem("invalid_command", 422)
        Ok(command) ->
          case propose(context, call, right.person, command) {
            Ok(id) -> wait(context, id)
            Error(NotStarted) -> denied()
            Error(Refused(machines.Invalid)) ->
              reply.problem("invalid_command", 422)
            Error(Refused(machines.Denied))
            | Error(Refused(machines.Stale))
            | Error(Refused(machines.Unavailable)) -> send_reply.unknown()
          }
      }
  }
}

type Failure {
  NotStarted
  Refused(machines.Failure)
}

fn propose(
  context: Context,
  call: Call,
  owner: String,
  command: String,
) -> Result(String, Failure) {
  let grant = call.grant
  let unavailable = Refused(machines.Unavailable)
  use tx <- storage.transaction(context.database, fn(_) { unavailable })
  use _ <- result.try(
    sessions.lock_claim(tx, grant.session_id, grant.turn_id, grant.claim_number)
    |> result.replace_error(NotStarted),
  )
  use entries <- result.try(
    history.read_history(history.postgres(tx), grant.turn_id)
    |> result.replace_error(unavailable),
  )
  use <- bool.guard(!started(entries, call), Error(NotStarted))
  machines.offer(
    tx,
    owner,
    grant.session_id,
    grant.turn_id,
    grant.claim_number,
    call.id,
    command,
  )
  |> result.map_error(Refused)
}

/// An exclusive dispatch has its own mark after the last model reply. A
/// correction or result after that mark is not another request to execute.
fn started(entries: List(history.Recorded), call: Call) -> Bool {
  let expected = history.ToolCall(call.id, call.tool, call.arguments)
  let #(asked, started) =
    list.fold(entries, #(False, False), fn(state, entry) {
      case entry.event {
        history.Said(history.ModelReply(tool_calls:, ..)) -> #(
          list.contains(tool_calls, expected),
          False,
        )
        history.CallStarted(id) -> #(state.0, state.0 && id == call.id)
        history.Said(history.ToolResult(call_id: id, ..)) if id == call.id -> #(
          False,
          False,
        )
        history.Said(history.ToolResult(..)) | history.Compacted(_) -> state
        history.CallHeld(_)
        | history.Said(history.User(_))
        | history.Said(history.System(_)) -> #(False, False)
      }
    })
  asked && started
}

/// No open transaction or pooled connection while the person decides.
fn wait(context: Context, id: String) -> Response {
  case machines.poll(context.database, id) {
    Ok(Some(answer)) -> send_reply.done(answer)
    Ok(None) -> {
      process.sleep(250)
      wait(context, id)
    }
    Error(_) -> send_reply.unknown()
  }
}
