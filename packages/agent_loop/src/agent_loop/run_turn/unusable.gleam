//// A reply that cannot be used: cut by the output limit or empty, and without a
//// call. Pure.

import agent_loop/ports
import agent_loop/run_turn/domain
import gleam/list
import gleam/string

pub type Verdict {
  /// The reply goes on as it is.
  Taken
  /// These words are journaled for the reply, then the note to the model.
  AskAgain(text: String, note: String)
  /// The output limit cut one reply too many.
  TooCut
}

/// An empty reply that was asked for again as often as allowed is taken as it
/// is: the turn ends without an answer.
pub fn judge(
  messages: List(ports.Message),
  completion: domain.Completion,
) -> Verdict {
  let again =
    in_a_row(list.reverse(messages), 0) < domain.unusable_replies_limit
  case completion.finish, completion.tool_calls {
    domain.Length, [] if again ->
      AskAgain(completion.text, domain.cut_reply_text)
    domain.Length, [] -> TooCut
    domain.Stop, [] | domain.ToolUse, [] ->
      case again && string.trim(completion.text) == "" {
        True -> AskAgain(domain.empty_reply_mark, domain.empty_reply_text)
        False -> Taken
      }
    domain.Length, [_, ..] | domain.Stop, [_, ..] | domain.ToolUse, [_, ..] ->
      Taken
  }
}

/// Unusable replies at the end of the transcript, with no other reply between
/// them. The messages come newest first.
fn in_a_row(newest: List(ports.Message), count: Int) -> Int {
  case newest {
    [ports.User(note), ports.Assistant(tool_calls: [], ..), ..rest]
      if note == domain.cut_reply_text || note == domain.empty_reply_text
    -> in_a_row(rest, count + 1)
    [ports.Assistant(..), ..] | [] -> count
    [ports.System(_), ..rest]
    | [ports.User(_), ..rest]
    | [ports.ToolResult(..), ..rest] -> in_a_row(rest, count)
  }
}
