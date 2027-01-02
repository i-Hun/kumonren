//// Whether the work on a card or its check waits because a limit on spending is
//// reached, for the page that shows it.

import gleam/bool
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/team_board/judge
import hub/team_board/shared.{type Board, type Problem}
import model_routes
import sessions
import task_assignments.{type Review}
import tasks

/// When the agent looks for money again. Nothing when it does not wait for any.
pub fn field(
  board: Board,
  task: tasks.Task,
  work: Option(sessions.Turn),
  review: Option(Review),
) -> Result(List(#(String, Json)), Problem) {
  let works = task.status == tasks.Running || task.status == tasks.Review
  use <- bool.guard(!works, Ok([]))
  let of_work = case work {
    Some(turn) -> [turn.turn_id, judge.usage_turn(turn.turn_id)]
    None -> []
  }
  let of_review = case review {
    Some(review) ->
      option.values([review.verification, review.opening])
      |> list.map(fn(opening) { opening.1 })
    None -> []
  }
  use time <- result.map(
    model_routes.money_wait(
      board.context.database,
      list.append(of_work, of_review),
    )
    |> result.replace_error(shared.Refused(tasks.TryAgain)),
  )
  case time {
    Some(time) -> [#("limit_looks_again_at", json.string(time))]
    None -> []
  }
}
