//// The messages that the model sees, computed from the history alone. Nothing
//// stores the copy, so nothing is lost with it. Pure.

import gleam/int
import gleam/list
import history/domain.{
  type Checkpoint, type Message, type Recorded, CallHeld, CallStarted, Compacted,
  ModelReply, ResultRemoved, ResultRetold, ResultShortened, Said, Summarized,
  System, ToolResult, User,
}
import history/excerpt

/// A message with the number of the event it comes from. A summary has the
/// number of the last event it covers.
pub type Line {
  Line(sequence: Int, message: Message)
}

pub type WorkingCopy {
  WorkingCopy(
    /// The messages before the first reply: the task. They always stay as is.
    opening: List(Line),
    /// The summary, if any, and the messages after it.
    rest: List(Line),
  )
}

/// The message that carries a summary. The prefix tells the model what it is.
pub const summary_prefix = "Summary of the earlier work:\n"

/// A tool result longer than `result_bytes` is shortened, edited or not. The
/// notice that says so and an edit add a few bytes of their own, and neither
/// makes a result longer than it was.
pub fn project(events: List(Recorded), result_bytes: Int) -> WorkingCopy {
  let edits = list.filter_map(events, edit)
  let #(opening, later) = list.split_while(events, is_opening)
  let #(covered, summary) =
    list.fold(events, #(0, []), fn(found, recorded) {
      case recorded.event {
        Compacted(Summarized(through:, summary:)) -> #(through, [
          Line(through, User(summary_prefix <> summary)),
        ])
        Said(_) | Compacted(_) | CallStarted(_) | CallHeld(_) -> found
      }
    })
  let kept =
    list.filter(later, fn(recorded) { recorded.sequence > covered })
    |> lines(edits, result_bytes)
  WorkingCopy(
    opening: lines(opening, [], result_bytes),
    rest: list.append(summary, kept),
  )
}

pub fn messages(copy: WorkingCopy) -> List(Message) {
  list.append(copy.opening, copy.rest) |> list.map(fn(line) { line.message })
}

fn is_opening(recorded: Recorded) -> Bool {
  case recorded.event {
    Said(System(_)) | Said(User(_)) -> True
    Said(ModelReply(..))
    | Said(ToolResult(..))
    | Compacted(_)
    | CallStarted(_)
    | CallHeld(_) -> False
  }
}

fn edit(recorded: Recorded) -> Result(#(Int, Checkpoint), Nil) {
  case recorded.event {
    Compacted(ResultRemoved(result:) as edit)
    | Compacted(ResultShortened(result:, ..) as edit)
    | Compacted(ResultRetold(result:, ..) as edit) -> Ok(#(result, edit))
    Compacted(Summarized(..)) | Said(_) | CallStarted(_) | CallHeld(_) ->
      Error(Nil)
  }
}

fn lines(
  events: List(Recorded),
  edits: List(#(Int, Checkpoint)),
  result_bytes: Int,
) -> List(Line) {
  // The latest edit of a result wins.
  let edits = list.reverse(edits)
  list.filter_map(events, fn(recorded) {
    let sequence = recorded.sequence
    case recorded.event {
      Said(ToolResult(call_id:, content:)) -> {
        let content = case list.key_find(edits, sequence) {
          Ok(edit) -> edited(sequence, content, edit, result_bytes)
          Error(Nil) -> shortened(sequence, content, result_bytes)
        }
        Ok(Line(sequence, ToolResult(call_id:, content:)))
      }
      Said(message) -> Ok(Line(sequence, message))
      Compacted(_) | CallStarted(_) | CallHeld(_) -> Error(Nil)
    }
  })
}

fn edited(
  sequence: Int,
  content: String,
  edit: Checkpoint,
  result_bytes: Int,
) -> String {
  case edit {
    ResultRemoved(..) -> smaller(notice(sequence, "removed"), content)
    ResultShortened(bytes:, ..) ->
      shortened(sequence, content, int.min(bytes, result_bytes))
    ResultRetold(text:, ..) ->
      smaller(
        notice(sequence, "retold")
          <> "\n"
          <> shortened(sequence, text, result_bytes),
        content,
      )
    // Not an edit of one result.
    Summarized(..) -> shortened(sequence, content, result_bytes)
  }
}

fn shortened(sequence: Int, content: String, bytes: Int) -> String {
  let size = excerpt.size(content)
  case size <= bytes {
    True -> content
    False -> {
      let head = excerpt.head(content, bytes - bytes / 3)
      let tail = excerpt.tail(content, bytes / 3)
      let left_out = size - excerpt.size(head) - excerpt.size(tail)
      let mark =
        notice(sequence, int.to_string(left_out) <> " bytes left out here")
      smaller(head <> "\n" <> mark <> "\n" <> tail, content)
    }
  }
}

/// A notice must not make a short result longer.
fn smaller(replacement: String, content: String) -> String {
  case excerpt.size(replacement) < excerpt.size(content) {
    True -> replacement
    False -> content
  }
}

fn notice(sequence: Int, what: String) -> String {
  "[tool result "
  <> int.to_string(sequence)
  <> ": "
  <> what
  <> "; the hub keeps the full text]"
}
