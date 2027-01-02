//// What a request may show of a long answer of a server. Pure.

import gleam/int
import gleam/list
import gleam/set
import gleam/string
import history/domain.{
  type Recorded, CallHeld, CallStarted, Compacted, ModelReply, Recorded, Said,
  System, ToolResult, User,
}
import history/excerpt

/// The tool of the engine that calls a server. The hub keeps its answer to be
/// read in parts.
const server_call = "call_tool"

/// A shorter answer is shown as any other result.
const untouched_bytes = 20_000

const server_bytes = 19_800

/// How `mcp_calls` begins a failure, and the most such a text takes: its cut,
/// its prefix and its warnings.
const failure_prefix = "the tool failed: "

const failure_bytes = 20_128

/// Room for what follows the beginning of a long answer.
const notice_bytes = 100

/// What `mcp_calls` writes after an answer that has left something out.
const left_out = "\n[the answer had more, which you may not see]"

/// The events in which a long answer of a server is only its beginning: JSON
/// may write its end several times longer than what was shown before.
pub fn capped(events: List(Recorded), result_bytes: Int) -> List(Recorded) {
  // Below the former cut, stay within the head of the old head/tail
  // excerpt. The middle could cost six bytes per character on the wire.
  let head = case result_bytes < untouched_bytes + notice_bytes {
    True -> result_bytes - result_bytes / 3
    False -> server_bytes
  }
  let bytes = int.clamp(result_bytes - notice_bytes, 0, head)
  let #(_, events) =
    list.map_fold(events, set.new(), fn(served, recorded) {
      case recorded.event {
        Said(ModelReply(tool_calls:, ..)) -> #(
          list.fold(tool_calls, served, fn(served, call) {
            case call.name == server_call {
              True -> set.insert(served, call.id)
              False -> set.delete(served, call.id)
            }
          }),
          recorded,
        )
        Said(ToolResult(call_id:, content:, image:)) ->
          case set.contains(served, call_id) && is_long(content) {
            True -> {
              let content = beginning(recorded.sequence, content, bytes)
              let result = ToolResult(call_id:, content:, image:)
              #(served, Recorded(recorded.sequence, Said(result)))
            }
            False -> #(served, recorded)
          }
        Said(System(_))
        | Said(User(_))
        | Compacted(_)
        | CallStarted(_)
        | CallHeld(_) -> #(served, recorded)
      }
    })
  events
}

/// A cut failure stays as it was stored before: its diagnostics take the place
/// of exactly that text.
fn is_long(content: String) -> Bool {
  let size = excerpt.size(content)
  let failure =
    string.starts_with(content, failure_prefix) && size <= failure_bytes
  size > untouched_bytes && !failure
}

/// The warnings at the end stay. Nothing else of the end is copied.
fn beginning(sequence: Int, content: String, bytes: Int) -> String {
  let warning = case string.ends_with(content, left_out) {
    True -> left_out
    False -> ""
  }
  let kept = case warning {
    "" -> content
    _ -> string.drop_end(content, string.length(left_out))
  }
  excerpt.head(content, bytes)
  <> "\n[read_result "
  <> int.to_string(sequence)
  <> cut_notice(kept)
  <> "]"
  <> warning
}

/// How much of the answer the hub kept, when it did not keep all of it.
fn cut_notice(content: String) -> String {
  let found =
    string.split(content, "\n[cut: the first ")
    |> list.drop(1)
    |> list.last
  case found {
    Error(Nil) -> ""
    Ok(end) ->
      case string.split(end, " ") {
        [kept, "of", all, "bytes]"] ->
          case is_size(kept) && is_size(all) {
            True -> "; cut: " <> kept <> " of " <> all <> " bytes"
            False -> ""
          }
        _ -> ""
      }
  }
}

/// A number of at most nine digits, so that the notice stays short.
fn is_size(text: String) -> Bool {
  string.length(text) <= 9 && int.parse(text) != Error(Nil)
}
