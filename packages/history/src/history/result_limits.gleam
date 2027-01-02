//// How much of each tool result a request shows.

import gleam/dict
import gleam/int
import gleam/list
import gleam/result
import gleam/set
import history/domain.{
  type Recorded, CallHeld, CallStarted, Compacted, ModelReply, Said, System,
  ToolResult, User,
}

/// The tool of the engine that calls a server. The hub keeps its answer whole,
/// to read in parts, and a request shows no more of it than this.
const server_call = "call_tool"

const server_bytes = 19_800

/// The limit of a result, by its number. The call before it says which tool it
/// is of.
pub fn of(events: List(Recorded), result_bytes: Int) -> fn(Int) -> Int {
  let server = int.min(result_bytes, server_bytes)
  let none = #(set.new(), dict.new())
  let #(_, found) =
    list.fold(events, none, fn(state, recorded) {
      let #(served, found) = state
      case recorded.event {
        Said(ModelReply(tool_calls:, ..)) -> #(
          list.fold(tool_calls, served, fn(served, call) {
            case call.name == server_call {
              True -> set.insert(served, call.id)
              False -> set.delete(served, call.id)
            }
          }),
          found,
        )
        Said(ToolResult(call_id:, ..)) ->
          case set.contains(served, call_id) {
            True -> #(served, dict.insert(found, recorded.sequence, server))
            False -> state
          }
        Said(System(_))
        | Said(User(_))
        | Compacted(_)
        | CallStarted(_)
        | CallHeld(_) -> state
      }
    })
  fn(sequence) { dict.get(found, sequence) |> result.unwrap(result_bytes) }
}
