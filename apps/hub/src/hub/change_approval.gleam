//// Whether this turn may record that it is about to open a change's pull
//// request. The gateway's question is checked again in `change_dispatch`.

import approvals
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/change_dispatch
import hub/context.{type Context, type McpTools}
import hub/mcp/caller
import hub/mcp/free_call
import hub/mcp/tools_api
import hub/reply
import hub/send_record
import identity
import mcp_calls
import mcp_hub
import mcp_plans
import task_changes.{type Binding}
import wisp.{type Response}

/// A used yes is for this turn's exact list, not an authority to dispatch
/// whatever tool happens to be last now.
pub fn require(
  context: Context,
  grant: identity.Grant,
  mcp: McpTools,
  change: Binding,
  plan: String,
  lines: String,
  denied: fn() -> Response,
  next: fn() -> Response,
) -> Response {
  use <- bool.lazy_guard(
    case change_dispatch.canonical(change) {
      Ok(#(expected, text, _)) -> plan != expected || lines != text
      Error(_) -> True
    },
    denied,
  )
  let turn = grant.turn_id
  use mode <- create_mode(context, grant, mcp, change, denied)
  // A standing change was allowed when its card was made. A tool that asks,
  // by a rule of the installation, still needs the person.
  case change.standing, mode == mcp_hub.allow, mode == mcp_hub.ask {
    Some(_), True, _ ->
      recorded(context, turn, plan, lines, False, denied, next)
    _, _, True -> {
      use <- used(context, turn, plan, denied)
      recorded(context, turn, plan, lines, True, denied, next)
    }
    _, _, False -> denied()
  }
}

/// The mode of the pinned create, which a switched-off tool does not have.
fn create_mode(
  context: Context,
  grant: identity.Grant,
  mcp: McpTools,
  change: Binding,
  denied: fn() -> Response,
  next: fn(mcp_hub.Mode) -> Response,
) -> Response {
  let create = {
    use #(_, _, create) <- result.try(
      change_dispatch.canonical(change) |> result.replace_error(Nil),
    )
    mcp_calls.read_call(create) |> result.replace_error(Nil)
  }
  case create, caller.of_grant(context, grant) {
    Error(Nil), _ -> denied()
    _, Error(refusal) -> tools_api.refused(refusal)
    Ok(#(tool, _)), Ok(who) ->
      case mcp_hub.describe_tool(mcp.catalog, who.scopes, tool) {
        Ok(description) -> next(description.mode)
        Error(refusal) if refusal == mcp_hub.NoSuchTool -> denied()
        Error(refusal) -> tools_api.unavailable(refusal)
      }
  }
}

fn used(
  context: Context,
  turn: String,
  plan: String,
  denied: fn() -> Response,
  next: fn() -> Response,
) -> Response {
  let request = send_record.request_id(turn, plan)
  case approvals.find_question(context.database, request) {
    Error(refusal) -> reply.approvals_failed(refusal)
    Ok(Some(question))
      if question.turn_id == turn
      && question.tool == caller.call_tools
      && question.state == approvals.Used
    -> next()
    Ok(_) -> denied()
  }
}

/// The record numbers nonblank lines from one, like the call list itself.
/// With `asked`, the last line must be one that the person was asked about.
fn recorded(
  context: Context,
  turn: String,
  plan: String,
  lines: String,
  asked: Bool,
  denied: fn() -> Response,
  next: fn() -> Response,
) -> Response {
  case
    mcp_calls.find_call(
      context.database,
      turn,
      plan,
      caller.call_tools,
      lines,
      None,
      None,
    )
  {
    Error(refusal) -> free_call.refused(refusal)
    Ok(mcp_calls.Finished(asks)) ->
      case mcp_plans.read_lines(lines), string.split_once(asks, "\n") {
        Ok(rows), Ok(#(numbers, _)) -> {
          let number = int.to_string(list.length(rows))
          case !asked || list.contains(string.split(numbers, ","), number) {
            True -> next()
            False -> denied()
          }
        }
        _, _ -> denied()
      }
    Ok(mcp_calls.New)
    | Ok(mcp_calls.Unfinished)
    | Ok(mcp_calls.Reused)
    | Ok(mcp_calls.TooMany) -> denied()
  }
}
