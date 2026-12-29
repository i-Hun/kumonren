//// What the cycles of a goal cost, and whether they reached its limits.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/time/timestamp
import hub/context.{type Context}
import hub/team_board/shared.{type Problem}
import task_goals
import tasks

/// The settled and held money of the turn of a cycle and of its judge.
pub fn cost(
  context: Context,
  cycle: task_goals.Cycle,
) -> Result(#(Int, Option(String)), Problem) {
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
    None -> Ok(#(judge, None))
    Some(turn_id) ->
      of_turn(context, turn_id)
      |> result.map(fn(c) { #(c + judge, Some(turn_id)) })
  }
}

pub fn of_turn(context: Context, turn_id: String) -> Result(Int, Problem) {
  context.turn_costs([turn_id])
  |> result.map(fn(costs) {
    // A turn without requests is not in the answer: it cost nothing.
    use sum, #(_, cost) <- list.fold(costs, 0)
    sum + cost.settled_micro + cost.held_micro
  })
  |> result.replace_error(shared.Refused(tasks.TryAgain))
}

/// Why the attempt with these cycles may not go on: its deadline or its budget.
pub fn limit_reached(
  context: Context,
  goal: task_goals.Goal,
  cycles: List(task_goals.Cycle),
) -> Result(Option(String), Problem) {
  let #(now, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  let late = case goal.deadline {
    Some(deadline) -> now >= deadline
    None -> False
  }
  use <- bool.guard(late, Ok(Some("goal: the deadline has passed")))
  case goal.budget_micro {
    None -> Ok(None)
    Some(budget) -> {
      use spent <- result.map(
        list.try_fold(cycles, 0, fn(sum, cycle) {
          cost(context, cycle)
          |> result.map(fn(price) { int.add(sum, price.0) })
        }),
      )
      case spent >= budget {
        True -> Some("goal: the budget of the card is used up")
        False -> None
      }
    }
  }
}

/// The same output of a command in so many cycles is no progress.
const same_outputs = 3

pub fn no_progress(
  goal: task_goals.Goal,
  before: List(task_goals.Cycle),
  judged: task_goals.Judged,
) -> Bool {
  let same = fn(cycle: task_goals.Cycle) {
    option.map(cycle.judged, fn(last) { last.evidence_digest })
    == Some(judged.evidence_digest)
  }
  let needed = case goal.check {
    task_goals.Command(_) -> same_outputs - 1
    task_goals.Judge -> 1
  }
  let last = list.take(before, needed)
  list.length(last) == needed && list.all(last, same)
}
