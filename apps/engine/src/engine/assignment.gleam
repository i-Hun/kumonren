//// What one agent does in a turn. The turn itself runs the same way for all of
//// them.

import agent_loop.{
  type Message, type ToolCall, type ToolReport, type TurnEntry, type TurnTool,
}
import engine/hub_client.{type Answer}
import gleam/option.{type Option, None, Some}

/// What the turn loop needs to know about an agent.
pub type Assignment {
  Assignment(
    /// The first messages of a new turn.
    opening: List(Message),
    tools: List(TurnTool),
    /// Runs one call, in a process of its own.
    execute: fn(ToolCall) -> ToolReport,
    /// Looks up a dispatched keyed call without running tool hooks.
    resume_keyed: Option(KeyedRecovery),
    /// Gets the journal as the last engine left it, before anything is done.
    journal_read: fn(List(TurnEntry)) -> Nil,
    /// Turns the final text into an answer.
    answer: fn(List(TurnEntry), String) -> Result(Answer, NoAnswer),
  )
}

pub type KeyedRecovery {
  KeyedRecovery(
    bash: fn(ToolCall, Bool) -> List(ToolReport),
    matches: fn(ToolCall) -> Bool,
    run: fn(ToolCall, Bool) -> List(ToolReport),
  )
}

pub fn with_recovery(
  ports: agent_loop.TurnPorts,
  assignment: Assignment,
  reported: fn(List(ToolReport)) -> List(ToolReport),
) -> agent_loop.TurnPorts {
  case assignment.resume_keyed {
    None -> ports
    Some(recover) ->
      ports
      |> agent_loop.with_keyed_resume(
        Some(fn(call, started) { reported(recover.bash(call, started)) }),
      )
      |> agent_loop.with_additional_keyed_resume(
        recover.matches,
        fn(call, started) { reported(recover.run(call, started)) },
      )
  }
}

/// Why the final text is no answer.
pub type NoAnswer {
  EmptyAnswer
  InvalidReport(agent_loop.Refusal)
}

/// The code with which the turn fails.
pub fn no_answer_code(no_answer: NoAnswer) -> String {
  case no_answer {
    EmptyAnswer -> "empty_answer"
    InvalidReport(refusal) -> agent_loop.refusal_code(refusal)
  }
}
