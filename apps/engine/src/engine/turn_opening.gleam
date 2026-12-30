//// Start a regular turn or use the journal kept by an earlier engine.

import agent_loop.{type PortError, type TurnEntry}
import engine/assignment.{type Assignment}
import engine/hub_client.{type Send, type Turn}
import engine/journal
import engine/project_context
import engine/script
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result

/// A new turn runs its trigger before the first messages. A trigger that leaves
/// nothing for the model to do also gives its answer.
pub fn read(
  send: Send,
  turn: Turn,
  assignment: Assignment,
  config: agent_loop.TurnConfig,
  script: fn() -> script.Scripted,
  context: fn() -> Option(String),
) -> Result(#(List(TurnEntry), Option(String)), PortError) {
  use entries <- result.try(journal.read(send, turn))
  assignment.journal_read(entries)
  case entries {
    [] -> {
      let #(more, answer) = case script() {
        script.NoScript -> #([], None)
        script.Nothing(answer:) -> #([], Some(answer))
        script.Something(note:) -> #([agent_loop.user_message(note)], None)
      }
      let context = project_context.messages(context, answer)
      let opening =
        list.flatten([assignment.opening, context, more])
        |> list.map(agent_loop.said)
      journal.record(send, turn, 0, opening, journal.Opening(config), [])
      |> result.replace(#(opening, answer))
    }
    [_, ..] -> Ok(#(entries, None))
  }
}
