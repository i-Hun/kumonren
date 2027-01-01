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

/// The hub holds the configured limit of requests and the money limits. This
/// one only ends a loop that a hub never stops.
const request_limit = 10_000

pub fn config(assignment: Assignment) -> agent_loop.TurnConfig {
  agent_loop.turn_config(
    tools: assignment.tools,
    request_limit:,
    context_window: 0,
    max_output_tokens: 0,
  )
}

pub fn messages(
  assignment: Assignment,
  context: fn() -> Option(String),
  notes: List(agent_loop.Message),
  answer: Option(String),
) -> List(agent_loop.Message) {
  list.flatten([
    assignment.opening,
    project_context.messages(context, answer),
    notes,
  ])
}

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
      let opening =
        messages(assignment, context, more, answer) |> list.map(agent_loop.said)
      journal.record(send, turn, 0, opening, journal.Opening(config), [])
      |> result.replace(#(opening, answer))
    }
    [_, ..] -> Ok(#(entries, None))
  }
}
