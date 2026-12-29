//// What the engine adds after the question: project files, a script.

import agent_loop
import gleam/list
import history.{ModelReply, Said, ToolResult}

pub type NotANote {
  NotANote
}

pub fn messages(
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
