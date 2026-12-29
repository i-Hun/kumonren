//// The agent that compares two reports. It has no sandbox.

import agent_loop.{type Task}
import engine/assignment.{type Assignment, Assignment, InvalidReport}
import engine/hub_client.{type Send, type Turn}
import engine/sending
import engine/tools
import gleam/list
import gleam/option.{None}
import gleam/result

/// Its answer is checked against the reports that the turn has read.
pub fn assignment(send: Send, turn: Turn, task: Task) -> Assignment {
  Assignment(
    opening: agent_loop.report_messages(task),
    tools: list.append(tools.all(task), sending.offered(turn)),
    execute: fn(call) {
      use <- sending.run_or(send, turn, call)
      tools.run(send, turn, task, call)
    },
    resume_keyed: None,
    journal_read: fn(_) { Nil },
    answer: fn(entries, text) {
      agent_loop.report_answer(task, entries:, text:)
      |> result.map(fn(answer) {
        hub_client.Answer(
          text: agent_loop.answer_json(answer),
          private_draft: answer.draft,
        )
      })
      |> result.map_error(InvalidReport)
    },
  )
}
