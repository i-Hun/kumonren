//// A card that the agent adds to the personal board of its person, alone or as
//// a part of a plan or a project.

import audit
import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/card_model
import hub/card_priority
import hub/personal_changes as changes
import hub/personal_plan as plan
import hub/personal_work.{type Call} as work
import hub/task_answer.{type Problem, Refused}
import hub/tasks_request.{type Wanted}
import hub/team_board/shared
import task_assignments
import task_goals
import task_models
import task_personal
import task_priority
import task_stuck
import tasks

/// Check new choices inside the transaction. A replay after a catalogue
/// change is a read, not permission to select a retired name again.
pub fn validate(
  call: Call,
  outcome: tasks.Outcome,
  model: Option(String),
) -> Result(Nil, Problem) {
  case outcome {
    tasks.Repeated -> Ok(Nil)
    tasks.Applied ->
      card_model.validate(call.context, model) |> task_answer.refusable
  }
}

const unassigned = plan.Target(None, [], task_assignments.no_review)

fn target(
  call: Call,
  owner: String,
  wanted: Wanted,
) -> Result(plan.Target, Problem) {
  case wanted.assignee {
    None -> Ok(plan.Target(..unassigned, parents: wanted.waits_for))
    Some("me") | Some("draft") | Some("agent") -> {
      use <- bool.guard(
        wanted.part_of != None,
        Error(Refused(tasks.Invalid("part_of"))),
      )
      let assignee = case wanted.assignee {
        Some("me") -> Some(owner)
        other -> other
      }
      let board = shared.personal(call.context, owner, audit.Engine)
      // The person accepts the result of a project, not of each part.
      let acceptance = case wanted.project {
        None -> shared.acceptance(board, assignee)
        Some(_) -> task_assignments.no_review
      }
      Ok(plan.Target(assignee, wanted.waits_for, acceptance))
    }
    Some(_) -> Error(Refused(tasks.Invalid("assignee")))
  }
}

/// What the card is checked against until it passes, if the chat said so.
fn goal(wanted: Wanted) -> Result(Option(task_goals.Goal), Problem) {
  let #(criterion, check) = case wanted.check_command, wanted.done_when {
    None, None -> #(None, task_goals.Judge)
    Some(command), criterion -> #(
      Some(option.unwrap(criterion, "The command succeeds: " <> command)),
      task_goals.Command(command),
    )
    None, criterion -> #(criterion, task_goals.Judge)
  }
  case criterion {
    None -> Ok(None)
    Some(criterion) -> {
      use <- bool.guard(
        wanted.assignee != Some("agent"),
        Error(Refused(tasks.Invalid("assignee"))),
      )
      let goal =
        task_goals.Goal(
          criterion:,
          check:,
          max_cycles: task_goals.default_cycles,
          budget_micro: None,
          deadline: None,
        )
      task_goals.check_goal(goal)
      |> task_answer.refusable
      |> result.replace(Some(goal))
    }
  }
}

pub fn add(
  call: Call,
  owner: String,
  wanted: Wanted,
) -> Result(tasks.Task, Problem) {
  use target <- result.try(target(call, owner, wanted))
  use goal <- result.try(goal(wanted))
  use priority <- result.try(
    card_priority.or_normal(wanted.priority) |> task_answer.refusable,
  )
  // Another whole is another request: it must not share the part.
  let id = work.derived(call, "task", [option.unwrap(wanted.part_of, "")])
  let model = option.flatten(wanted.model)
  let new = fn(model, chat, priority) {
    let tasks_request.Card(title, body) = wanted.card
    plan.create(call, id, title, body, target, model, chat, priority)
  }
  let created = new(model, Some(call.chat_model), priority)
  // Only this turn's deterministic add id can name a pre-model tool receipt.
  // Match its complete original payload. Never insert with a missing origin.
  let legacy =
    target == unassigned
    && priority == task_priority.normal
    && wanted.model == None
    && created == Error(Refused(tasks.IdReused))
  use outcome <- result.try(case legacy {
    False -> created
    True -> {
      use old <- result.try(new(None, None, priority))
      case old {
        tasks.Repeated -> Ok(old)
        tasks.Applied -> Error(Refused(tasks.IdReused))
      }
    }
  })
  use _ <- result.try(validate(call, outcome, model))
  use _ <- result.try(case goal, outcome {
    Some(goal), tasks.Applied ->
      task_goals.set_goal(task_goals.postgres(call.tx), id, Some(goal))
      |> task_answer.refusable
    Some(_), tasks.Repeated | None, tasks.Repeated | None, tasks.Applied ->
      Ok(Nil)
  })
  // A part of a project reports to the conversation of the project instead.
  let own_origin =
    target.assignee != None
    && wanted.project == None
    && outcome == tasks.Applied
  use _ <- result.try(case own_origin {
    True ->
      task_personal.origin(
        call.tx,
        call.board,
        id,
        call.grant.session_id,
        call.grant.turn_id,
      )
      |> task_answer.refusable
    False -> Ok(Nil)
  })
  use _ <- result.try(case wanted.project, outcome {
    Some(_), _ if target.assignee == None ->
      Error(Refused(tasks.Invalid("project")))
    Some(project), tasks.Applied -> changes.extend(call, owner, id, project)
    Some(_), tasks.Repeated | None, tasks.Repeated | None, tasks.Applied ->
      Ok(Nil)
  })
  use _ <- result.try(case own_origin {
    True ->
      task_stuck.noted_idea(call.tx, id, target.assignee)
      |> task_answer.refusable
    False -> Ok(Nil)
  })
  use part <- result.try(work.get(call, id))
  case wanted.part_of {
    None -> Ok(part)
    Some(whole_id) -> add_part(call, owner, part, whole_id, legacy)
  }
}

/// Creation, release and linking commit together. A retry can also finish a
/// split interrupted before this was one transaction, but never reopen it.
fn add_part(
  call: Call,
  owner: String,
  part: tasks.Task,
  whole_id: String,
  legacy: Bool,
) -> Result(tasks.Task, Problem) {
  use _ <- result.try(work.lock_plan(call, part.task_id))
  use _ <- result.try(
    work.lock_plan(call, whole_id)
    |> result.map_error(task_answer.field("part_of")),
  )
  use whole <- result.try(work.get(call, whole_id))
  use <- bool.guard(
    part.status == tasks.Done
      || part.status == tasks.Cancelled
      || list.contains(whole.parents, part.task_id),
    Ok(part),
  )
  use _ <- result.try(changes.not_above(call, owner, whole_id))
  use _ <- result.try(case whole.status {
    tasks.Todo | tasks.Ready -> Ok(Nil)
    tasks.Running if legacy ->
      task_models.release_legacy(
        call.tx,
        call.board,
        whole_id,
        whole.claim_no,
        call.grant.session_id,
        call.grant.turn_id,
      )
      |> task_answer.refusable
    tasks.Running -> work.release(call, whole)
    tasks.Blocked | tasks.Review | tasks.Done | tasks.Cancelled ->
      Error(Refused(tasks.NotAllowed))
  })
  use _ <- result.map(
    tasks.link(call.store, call.board, part.task_id, whole_id)
    |> task_answer.refusable,
  )
  part
}
