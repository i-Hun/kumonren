//// The plan of a card and its deferred start, as a member changes them.

import gleam/bool
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/access
import hub/card_history
import hub/task_evidence as evidence
import hub/team_board/shared.{type Board, type Problem}
import task_goals
import tasks

pub fn unschedule(board: Board, task_id: String) -> Result(Nil, Problem) {
  task_goals.unschedule(shared.goals(board.context), task_id, note: "")
  |> shared.refusable
}

/// A schedule was of the old assignee. A personal card keeps its time: without
/// one it would start at once.
pub fn reassigned(
  board: Board,
  task: tasks.Task,
  assignee: Option(String),
  outcome: tasks.Outcome,
) -> Result(tasks.Outcome, Problem) {
  case
    outcome == tasks.Applied && board.owner == None && task.assignee != assignee
  {
    True -> unschedule(board, task.task_id) |> result.replace(outcome)
    False -> Ok(outcome)
  }
}

/// Nothing stops in a personal card that only waits for its time.
pub fn stopped(
  board: Board,
  task: tasks.Task,
  outcome: tasks.Outcome,
) -> Result(tasks.Outcome, Problem) {
  let waiting = task.status == tasks.Todo || task.status == tasks.Ready
  case board.owner != None && waiting {
    True -> Ok(outcome)
    False -> unschedule(board, task.task_id) |> result.replace(outcome)
  }
}

/// The attempt that the member saw, of a card of the agent.
fn of_the_agent(
  task: tasks.Task,
  revision: Int,
  field: String,
) -> Result(Nil, Problem) {
  use <- bool.guard(
    task.assignee != Some(shared.agent),
    Error(shared.Refused(tasks.Invalid(field))),
  )
  use <- bool.guard(
    task.claim_no != revision,
    Error(shared.Refused(tasks.StaleClaim)),
  )
  Ok(Nil)
}

pub fn plan(
  board: Board,
  task: tasks.Task,
  revision: Int,
  wanted: Option(Option(task_goals.Goal)),
) -> Result(tasks.Outcome, Problem) {
  use goal <- result.try(option.to_result(
    wanted,
    shared.Refused(tasks.Invalid("plan")),
  ))
  use _ <- result.try(of_the_agent(task, revision, "plan"))
  use _ <- result.try(
    evidence.check_criteria_for(task.body, goal != None, task.agent_review)
    |> shared.refusable,
  )
  let goals = shared.goals(board.context)
  use now <- result.try(
    task_goals.plan(goals, task.task_id) |> shared.refusable,
  )
  use <- bool.guard(now.goal == goal, Ok(tasks.Repeated))
  task_goals.set_goal_if_current(goals, task, goal)
  |> result.replace(tasks.Applied)
  |> shared.refusable
}

/// What would refuse the wait of a new card, so that no card is left without
/// the time it asked for.
pub fn may_wait(
  board: Board,
  assignee: Option(String),
  goal: Option(task_goals.Goal),
  at: Int,
) -> Result(Nil, Problem) {
  use <- bool.guard(
    assignee != Some(shared.agent),
    Error(shared.Refused(tasks.Invalid("start_at"))),
  )
  use <- bool.guard(
    access.sandbox(board.context) == None,
    Error(shared.NoSandbox),
  )
  use <- bool.guard(
    !task_goals.storable(at) || after_deadline(goal, at),
    Error(shared.Refused(tasks.Invalid("start_at"))),
  )
  Ok(Nil)
}

fn after_deadline(goal: Option(task_goals.Goal), at: Int) -> Bool {
  case goal {
    Some(task_goals.Goal(deadline: Some(deadline), ..)) -> deadline <= at
    Some(task_goals.Goal(deadline: None, ..)) | None -> False
  }
}

/// The hub starts the card when it is due, as this member.
pub fn schedule(
  board: Board,
  person_id: String,
  task: tasks.Task,
  revision: Int,
  start_at: Option(Int),
) -> Result(tasks.Outcome, Problem) {
  use at <- result.try(option.to_result(
    start_at,
    shared.Refused(tasks.Invalid("start_at")),
  ))
  use _ <- result.try(of_the_agent(task, revision, "start_at"))
  use <- bool.guard(
    access.sandbox(board.context) == None,
    Error(shared.NoSandbox),
  )
  let goals = shared.goals(board.context)
  use now <- result.try(
    task_goals.plan(goals, task.task_id) |> shared.refusable,
  )
  use <- bool.guard(
    after_deadline(now.goal, at),
    Error(shared.Refused(tasks.Invalid("start_at"))),
  )
  let wanted = Some(task_goals.Start(at:, by: person_id))
  use <- bool.guard(now.start == wanted, Ok(tasks.Repeated))
  use _ <- result.map(
    task_goals.schedule_if_current(goals, task, at:, by: person_id)
    |> shared.refusable,
  )
  card_history.scheduled(board, task.task_id, person_id)
  tasks.Applied
}

/// A new card that waits. A replay after the start leaves the started card alone.
pub fn wait(
  board: Board,
  person: String,
  task_id: String,
  at: Int,
) -> Result(Nil, Problem) {
  use task <- result.try(shared.get(board, task_id))
  use <- bool.guard(task.claim_no != 0, Ok(Nil))
  schedule(board, person, task, 0, Some(at)) |> result.replace(Nil)
}

/// Only a card of the agent has a plan.
pub fn goal_of_the_agent(
  assignee: Option(String),
  plan: Option(Option(task_goals.Goal)),
) -> Result(Nil, Problem) {
  case plan {
    None -> Ok(Nil)
    Some(goal) -> {
      use <- bool.guard(
        assignee != Some(shared.agent),
        Error(shared.Refused(tasks.Invalid("plan"))),
      )
      case goal {
        Some(goal) -> task_goals.check_goal(goal) |> shared.refusable
        None -> Ok(Nil)
      }
    }
  }
}

/// A repeat writes the plan only if the first call did not, and only while the
/// card has not started.
pub fn plan_new(
  board: Board,
  task_id: String,
  plan: Option(Option(task_goals.Goal)),
  outcome: tasks.Outcome,
) -> Result(Nil, Problem) {
  let goals = shared.goals(board.context)
  case plan {
    Some(Some(goal)) -> {
      use now <- result.try(task_goals.plan(goals, task_id) |> shared.refusable)
      use <- bool.guard(outcome == tasks.Repeated && now.goal != None, Ok(Nil))
      case task_goals.set_goal(goals, task_id, Some(goal)) {
        Error(tasks.NotAllowed) if outcome == tasks.Repeated -> Ok(Nil)
        Ok(Nil) -> Ok(Nil)
        Error(tasks.NotAllowed as refusal)
        | Error(tasks.Invalid(..) as refusal)
        | Error(tasks.UnknownTask as refusal)
        | Error(tasks.IdReused as refusal)
        | Error(tasks.Cycle as refusal)
        | Error(tasks.StaleClaim as refusal)
        | Error(tasks.ClaimKeyReused as refusal)
        | Error(tasks.TryAgain as refusal)
        | Error(tasks.Failed(..) as refusal) -> Error(shared.Refused(refusal))
      }
    }
    Some(None) | None -> Ok(Nil)
  }
}
