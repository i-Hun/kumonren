//// Server results of earlier turns of the same conversation. A later turn
//// lists and reads them under the contract of any saved answer: it may still
//// use the tool, and the receipt of that very call and route holds this text.

import approvals
import gleam/bit_array
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option}
import gleam/result
import gleam/string
import history
import hub/approval_target
import hub/context.{type Context, type McpTools}
import hub/history_wire.{type Listed, Listed}
import hub/mcp/bindings
import hub/mcp/caller.{type Caller}
import hub/send_record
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

/// The list of earlier turns names no more results than this.
const listed_rows = 20

/// Bytes of the arguments of an earlier call that the list shows.
const preview_bytes = 256

/// Room in the event for what is not a line of the list.
const event_room = 1024

/// The newest of the earlier turns, oldest first, under their numbers across
/// turns.
pub fn list(
  context: Context,
  grant: identity.Grant,
) -> Result(List(Listed), history.Refusal) {
  case servers(context, grant) {
    option.None -> Ok([])
    option.Some(mcp) -> {
      use ids <- result.try(earlier(context, grant))
      newest(context, grant, mcp, list.reverse(ids), [])
    }
  }
}

/// `turns` are newest first, `found` oldest first.
fn newest(
  context: Context,
  grant: identity.Grant,
  mcp: McpTools,
  turns: List(#(Int, String)),
  found: List(Listed),
) -> Result(List(Listed), history.Refusal) {
  let left = listed_rows - list.length(found)
  case turns {
    [#(message, turn_id), ..rest] if left > 0 -> {
      use events <- result.try(history.read_history(context.history, turn_id:))
      let calls = list.reverse(server_calls(events))
      use saved <- result.try(readable(
        context,
        grant,
        mcp,
        turn_id,
        events,
        calls,
        left,
      ))
      let rows =
        list.map(saved, fn(row) {
          let arguments = history.prefix(row.call.arguments, preview_bytes)
          Listed(
            ..row,
            result: message * turn_numbers + row.result,
            call: history.ToolCall(..row.call, arguments:),
            // The engine says that it is of an earlier turn.
            in_summary: False,
          )
        })
      newest(context, grant, mcp, rest, list.append(rows, found))
    }
    _ -> Ok(found)
  }
}

/// The list becomes one result of the turn, which an event of the history has
/// to hold: the oldest earlier rows go first. Current rows stay.
pub fn within_event(
  earlier: List(Listed),
  current: List(Listed),
) -> List(Listed) {
  let room =
    history.event_byte_limit
    - event_room
    - list.fold(current, 0, fn(sum, row) { sum + line_bytes(row) })
  let #(_, kept) =
    list.fold_right(earlier, #(room, []), fn(state, row) {
      let #(room, kept) = state
      let room = room - line_bytes(row)
      case room >= 0 {
        True -> #(room, [row, ..kept])
        False -> #(room, kept)
      }
    })
  list.append(kept, current)
}

/// No less than the line that the engine writes of a row.
fn line_bytes(row: Listed) -> Int {
  let words =
    int.to_string(row.result)
    <> ": "
    <> row.call.name
    <> " "
    <> row.call.arguments
    <> ", "
    <> int.to_string(row.bytes)
    <> " bytes, in the summary\n"
  bit_array.byte_size(<<words:utf8>>)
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
  let sequence = number % turn_numbers
  use ids <- result.try(earlier(context, grant))
  use turn_id <- result.try(
    list.key_find(ids, number / turn_numbers)
    |> result.replace_error(history.UnknownResult),
  )
  use events <- result.try(history.read_history(context.history, turn_id:))
  let calls =
    server_calls(events) |> list.filter(fn(row) { row.result == sequence })
  use saved <- result.try(readable(
    context,
    grant,
    mcp,
    turn_id,
    events,
    calls,
    1,
  ))
  case saved {
    [_, ..] -> Ok(#(turn_id, sequence))
    [] -> Error(history.UnknownResult)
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

fn server_calls(events: List(history.Recorded)) -> List(Listed) {
  history_wire.listed(events)
  |> list.filter(fn(listed) { listed.call.name == caller.call_tool })
}

/// Up to `left` of these calls of one turn whose saved answers this turn may
/// read, in the reverse of their order.
fn readable(
  context: Context,
  grant: identity.Grant,
  mcp: McpTools,
  turn_id: String,
  events: List(history.Recorded),
  calls: List(Listed),
  left: Int,
) -> Result(List(Listed), history.Refusal) {
  use <- bool.guard(calls == [], Ok([]))
  case caller.of_grant(context, grant) {
    Ok(who) ->
      list.try_fold(calls, #(left, []), fn(state, row) {
        let #(left, kept) = state
        use <- bool.guard(left == 0, Ok(state))
        use saved <- result.map(saved(context, who, mcp, turn_id, events, row))
        case saved {
          True -> #(left - 1, [row, ..kept])
          False -> state
        }
      })
      |> result.map(fn(state) { state.1 })
    Error(refusal) -> refused(refusal, [])
  }
}

/// Whether the receipt of this call, by this route, holds what the journal
/// shows as its result.
fn saved(
  context: Context,
  who: Caller,
  mcp: McpTools,
  turn_id: String,
  events: List(history.Recorded),
  row: Listed,
) -> Result(Bool, history.Refusal) {
  case mcp_calls.read_call(row.call.arguments) {
    Error(_) -> Ok(False)
    Ok(#(tool, arguments)) ->
      case bindings.route(who, mcp, tool) {
        Error(refusal) -> refused(refusal, False)
        Ok(route) -> {
          let id = row.call.id
          let text = content(events, row.result)
          case approvals.find_send(context.database, turn_id, id) {
            Error(refusal) -> Error(unapproved(refusal))
            Ok(option.Some(send)) ->
              send_record.matches(
                context,
                turn_id,
                id,
                send,
                tool,
                approval_target.bind(arguments, route),
              )
              |> result.map(fn(same) { same && send.result == text })
              |> result.map_error(unapproved)
            Ok(option.None) ->
              case
                mcp_calls.find_call(
                  context.database,
                  turn_id,
                  id,
                  tool,
                  arguments,
                  option.None,
                  option.Some(route),
                )
              {
                Ok(mcp_calls.Finished(result:)) ->
                  Ok(option.Some(result) == text)
                Ok(mcp_calls.New)
                | Ok(mcp_calls.Unfinished)
                | Ok(mcp_calls.Reused)
                | Ok(mcp_calls.TooMany) -> Ok(False)
                Error(mcp_calls.TryAgain) -> Error(history.TryAgain)
                Error(mcp_calls.Broken(detail:)) ->
                  Error(history.Failed(detail))
              }
          }
        }
      }
  }
}

fn content(
  events: List(history.Recorded),
  sequence: Int,
) -> option.Option(String) {
  list.find_map(events, fn(recorded) {
    case recorded.event {
      history.Said(history.ToolResult(content:, ..))
        if recorded.sequence == sequence
      -> Ok(content)
      history.Said(history.System(_))
      | history.Said(history.User(_))
      | history.Said(history.ModelReply(..))
      | history.Said(history.ToolResult(..))
      | history.Compacted(_)
      | history.CallStarted(_)
      | history.CallHeld(_) -> Error(Nil)
    }
  })
  |> option.from_result
}

/// A turn that is over or may not use the tool sees `nothing`; not knowing
/// never allows.
fn refused(
  refusal: mcp_hub.CallerRefusal,
  nothing: a,
) -> Result(a, history.Refusal) {
  case refusal {
    mcp_hub.NotSignedIn | mcp_hub.TurnOver -> Ok(nothing)
    mcp_hub.Undecided -> Error(history.TryAgain)
    mcp_hub.Broken(detail:) -> Error(history.Failed(detail))
  }
}

fn unapproved(refusal: approvals.Refusal) -> history.Refusal {
  case refusal == approvals.TryAgain {
    True -> history.TryAgain
    False -> history.Failed("approvals: " <> string.inspect(refusal))
  }
}
