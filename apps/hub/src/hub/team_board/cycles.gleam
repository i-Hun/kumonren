//// What the cycles of a goal cost.

import gleam/option.{None, Some}
import gleam/result
import hub/context.{type Context}
import hub/team_board/shared.{type Problem}
import task_goals
import tasks

/// The settled and held money of the turn of a cycle and of its judge.
pub fn cost(context: Context, cycle: task_goals.Cycle) -> Result(Int, Problem) {
  use turn_id <- result.try(case cycle.judged {
    Some(judged) -> Ok(Some(judged.turn_id))
    None -> {
      use entries <- result.map(shared.entries(context, cycle.session_id))
      shared.cycle_turn(entries, cycle)
      |> option.map(fn(turn) { turn.turn_id })
    }
  })
  let judge = case cycle.judged {
    Some(judged) -> judged.judge_cost_micro
    None -> 0
  }
  case turn_id {
    None -> Ok(judge)
    Some(turn_id) ->
      of_turn(context, turn_id) |> result.map(fn(c) { c + judge })
  }
}

pub fn of_turn(context: Context, turn_id: String) -> Result(Int, Problem) {
  context.turn_cost(turn_id)
  |> result.map(fn(cost) { cost.settled_micro + cost.held_micro })
  |> result.replace_error(shared.Refused(tasks.TryAgain))
}
