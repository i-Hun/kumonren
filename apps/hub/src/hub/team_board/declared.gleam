//// What the agent said in a turn about the end of its card.

import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/answer
import hub/answer_note
import hub/team_board/attempt_end
import hub/team_board/shared.{type Board, type Problem}
import task_assignments
import task_endings
import tasks

/// Why the agent said in this turn that it cannot finish the card.
pub fn block(
  board: Board,
  task_id: String,
  turn_id: String,
) -> Result(Option(String), Problem) {
  task_endings.declared_block(
    board.context.database,
    board: shared.id(board),
    task: task_id,
    turn_id:,
  )
  |> shared.refusable
}

/// The transitional plain-text block used by agents that don't call the tool.
pub fn fallback(
  stored: String,
) -> Option(#(String, Option(tasks.SystemNotice))) {
  let presented = answer_note.present(stored)
  let summary = answer.personal(presented) |> result.unwrap(presented)
  case string.trim(summary) {
    "Blocked:" <> reason ->
      case string.trim(reason) {
        "" -> Some(#("The agent needs input.", Some(tasks.AgentNeedsInput)))
        reason -> Some(#(string.slice(reason, 0, 4000), None))
      }
    _ -> None
  }
}

/// Blocks the card when the agent gave up in this turn, else goes on.
pub fn or_block(
  board: Board,
  task: tasks.Task,
  attempt: task_assignments.Attempted,
  turn_id: String,
  otherwise: fn() -> Result(Nil, Problem),
) -> Result(Nil, Problem) {
  use found <- result.try(block(board, task.task_id, turn_id))
  case found {
    None -> otherwise()
    Some(note) ->
      attempt_end.end_attempt(board, task, attempt, fn(claim_no) {
        tasks.block(
          board.store,
          board_id: shared.id(board),
          task_id: task.task_id,
          claim_no:,
          reason: tasks.NeedsInput,
          note:,
        )
      })
      |> result.replace(Nil)
  }
}
