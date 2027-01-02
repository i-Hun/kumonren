//// Server results of earlier turns of the same conversation. A later turn
//// lists and reads them while it may still use the tool that gave them.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option}
import gleam/result
import history
import hub/context.{type Context, type McpTools}
import hub/history_wire.{type Listed, Listed}
import hub/mcp/caller.{type Caller}
import identity
import mcp_calls
import mcp_hub
import sessions
import storage

/// An earlier result has the number of its message times this, plus the number
/// of its event. The results of the current turn are far below it.
const turn_numbers = 1_000_000

/// What a page of a server result of an earlier turn takes at most: the 19_800
/// that a request shows of it, less the room for what the engine adds.
const earlier_page_bytes = 19_544

/// An earlier turn without its journal: only what the list shows of it.
type Turn {
  Turn(
    message: Int,
    /// The server calls of it.
    calls: List(Listed),
  )
}

/// Oldest first, under their numbers across turns.
pub fn list(
  context: Context,
  grant: identity.Grant,
) -> Result(List(Listed), history.Refusal) {
  case servers(context, grant) {
    option.None -> Ok([])
    option.Some(mcp) -> {
      use ids <- result.try(earlier(context, grant))
      use turns <- result.try(list.try_map(ids, server_calls(context, _)))
      use turns <- result.map(visible(context, grant, mcp, turns))
      use turn <- list.flat_map(turns)
      use call <- list.map(turn.calls)
      Listed(
        ..call,
        result: turn.message * turn_numbers + call.result,
        in_summary: True,
      )
    }
  }
}

/// A page of at most `bytes`. A number below those of earlier turns names an
/// event of the current one. A result that the turn may not see is as unknown
/// as one that never was.
pub fn read(
  context: Context,
  grant: identity.Grant,
  number: Int,
  offset: Int,
  bytes: Int,
) -> Result(history.Part, history.Refusal) {
  use #(turn_id, event, bytes) <- result.try(case number < turn_numbers {
    True -> Ok(#(grant.turn_id, number, bytes))
    False ->
      case servers(context, grant) {
        option.None -> Error(history.UnknownResult)
        option.Some(mcp) -> {
          use #(turn_id, sequence) <- result.map(find_earlier(
            context,
            grant,
            mcp,
            number,
          ))
          #(turn_id, sequence, int.min(bytes, earlier_page_bytes))
        }
      }
  })
  history.read_result(context.history, turn_id:, result: event, offset:, bytes:)
}

fn find_earlier(
  context: Context,
  grant: identity.Grant,
  mcp: McpTools,
  number: Int,
) -> Result(#(String, Int), history.Refusal) {
  let message = number / turn_numbers
  let sequence = number % turn_numbers
  use ids <- result.try(earlier(context, grant))
  use id <- result.try(
    list.key_find(ids, message) |> result.replace_error(history.UnknownResult),
  )
  use turn <- result.try(server_calls(context, #(message, id)))
  let calls = list.filter(turn.calls, fn(call) { call.result == sequence })
  use seen <- result.try(visible(context, grant, mcp, [Turn(..turn, calls:)]))
  case seen {
    [Turn(calls: [_, ..], ..)] -> Ok(#(id, sequence))
    _ -> Error(history.UnknownResult)
  }
}

/// Without servers or the tool that calls them no journal is read.
fn servers(context: Context, grant: identity.Grant) -> Option(McpTools) {
  case list.contains(grant.tools, caller.call_tool) {
    True -> context.mcp
    False -> option.None
  }
}

/// Oldest first, each as its message number and its id.
fn earlier(
  context: Context,
  grant: identity.Grant,
) -> Result(List(#(Int, String)), history.Refusal) {
  sessions.earlier_turns(context.database, grant.turn_id)
  |> result.map(list.reverse)
  |> result.map_error(fn(failure) {
    case failure {
      storage.Unavailable -> history.TryAgain
      storage.Constraint(name:) -> history.Failed("constraint " <> name)
      storage.Defect(detail:) -> history.Failed(detail)
    }
  })
}

fn server_calls(
  context: Context,
  turn: #(Int, String),
) -> Result(Turn, history.Refusal) {
  let #(message, turn_id) = turn
  use events <- result.map(history.read_history(context.history, turn_id:))
  let calls =
    history_wire.listed(events)
    |> list.filter(fn(listed) { listed.call.name == caller.call_tool })
  Turn(message:, calls:)
}

/// Only the calls of tools that this turn may still see.
fn visible(
  context: Context,
  grant: identity.Grant,
  mcp: McpTools,
  turns: List(Turn),
) -> Result(List(Turn), history.Refusal) {
  let none = list.map(turns, fn(turn) { Turn(..turn, calls: []) })
  use <- bool.guard(list.all(turns, fn(turn) { turn.calls == [] }), Ok(none))
  case caller.of_grant(context, grant) {
    Ok(who) -> seen_by(who, mcp, turns)
    Error(mcp_hub.NotSignedIn) | Error(mcp_hub.TurnOver) -> Ok(none)
    Error(mcp_hub.Undecided) -> Error(history.TryAgain)
    Error(mcp_hub.Broken(detail:)) -> Error(history.Failed(detail))
  }
}

fn seen_by(
  who: Caller,
  mcp: McpTools,
  turns: List(Turn),
) -> Result(List(Turn), history.Refusal) {
  let catalog = caller.catalog(who, mcp.catalog)
  use turn <- list.try_map(turns)
  use calls <- result.map(
    list.try_map(turn.calls, fn(listed) {
      case mcp_calls.read_call(listed.call.arguments) {
        Error(_) -> Ok(Error(Nil))
        Ok(#(reference, _)) ->
          case mcp_hub.describe_tool(catalog, who.scopes, reference) {
            Ok(_) -> Ok(Ok(listed))
            Error(mcp_hub.NoSuchTool) -> Ok(Error(Nil))
            Error(mcp_hub.CatalogBroken(detail:)) ->
              Error(history.Failed(detail))
            // Nobody could tell now, and that never allows.
            Error(mcp_hub.CatalogUnavailable)
            | Error(mcp_hub.SecretStoreUnavailable)
            | Error(mcp_hub.BadServerName)
            | Error(mcp_hub.BadServer(..))
            | Error(mcp_hub.ServerNameTaken)
            | Error(mcp_hub.NoSuchServer)
            | Error(mcp_hub.BadHeader)
            | Error(mcp_hub.BadKey)
            | Error(mcp_hub.PersonalKeys)
            | Error(mcp_hub.NotConnected(..)) -> Error(history.TryAgain)
          }
      }
    }),
  )
  Turn(..turn, calls: result.values(calls))
}
