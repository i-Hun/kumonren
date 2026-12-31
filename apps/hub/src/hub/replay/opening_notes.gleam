//// What the engine adds after the question: project files, a script.

import agent_loop
import gleam/list
import history.{ModelReply, Said, ToolResult}

pub type NotANote {
  NotANote
}

pub fn messages(
  events: List(history.Event),
  worktree: Bool,
) -> Result(List(agent_loop.Message), NotANote) {
  case worktree {
    True -> command_notes(events, [])
    False -> ordinary_notes(events)
  }
}

fn ordinary_notes(
  events: List(history.Event),
) -> Result(List(agent_loop.Message), NotANote) {
  list.try_map(events, fn(event) {
    case event {
      Said(history.User(text)) -> Ok(agent_loop.user_message(text))
      Said(history.System(_))
      | Said(ModelReply(..))
      | Said(ToolResult(..))
      | history.Compacted(_)
      | history.CallStarted(_)
      | history.CallHeld(_) -> Error(NotANote)
    }
  })
}

/// An explicit switch was answered by the engine, not a paid model request.
fn command_notes(
  events: List(history.Event),
  notes: List(agent_loop.Message),
) -> Result(List(agent_loop.Message), NotANote) {
  case events {
    [Said(ModelReply(text, "", []))] if text != "" ->
      Ok(list.reverse([agent_loop.assistant_message(text, "", []), ..notes]))
    [Said(history.User(text)), ..rest] ->
      command_notes(rest, [agent_loop.user_message(text), ..notes])
    _ -> Error(NotANote)
  }
}
