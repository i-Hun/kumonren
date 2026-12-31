//// Changes of cards that have not started, as the agent makes them.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/card_policy
import hub/person_calls
import hub/personal_work.{type Call} as work
import hub/task_answer.{type Problem, AskThePerson, Refused}
import hub/task_evidence
import person_autonomy
import task_comments
import task_plans
import task_stuck
import tasks

fn invalid(field: String) -> Result(a, Problem) {
  Error(Refused(tasks.Invalid(field)))
}

/// What this conversation writes into a card never runs with more autonomy
/// than the conversation has.
pub fn not_above(
  call: Call,
  owner: String,
  task: String,
) -> Result(Nil, Problem) {
  use found <- result.try(work.get(call, task))
  use above <- result.try(
    card_policy.above(
      call.context,
      call.tx,
      owner,
      call.grant.session_id,
      found,
    )
    |> result.replace_error(Refused(tasks.TryAgain)),
  )
  use <- bool.guard(above, Error(AskThePerson))
  Ok(Nil)
}

/// Adds a new card to a project that has not ended. It shares the start of the
/// project: a held plan stays held as a whole.
pub fn extend(
  call: Call,
  owner: String,
  task: String,
  project: String,
) -> Result(Nil, Problem) {
  use found <- result.try(
    task_plans.membership(call.tx, call.board, project)
    |> task_answer.refusable,
  )
  use plan <- result.try(case found {
    Some(plan) if plan.project == project -> Ok(plan)
    Some(_) | None -> invalid("project")
  })
  use _ <- result.try(untried(call, project))
  use _ <- result.try(not_above(call, owner, project))
  use runs <- result.try(case plan.held {
    True -> Ok(False)
    False -> grows(call, owner, project)
  })
  use _ <- result.try(
    task_plans.join(call.tx, task, project, plan.held || !runs)
    |> task_answer.refusable,
  )
  use _ <- result.try(case runs {
    True ->
      task_stuck.noted(call.tx, call.board, task, "grow")
      |> task_answer.refusable
    False -> Ok(Nil)
  })
  use _ <- result.try(
    task_plans.report_like(call.tx, task, project) |> task_answer.refusable,
  )
  tasks.link(call.store, call.board, task, project)
  |> task_answer.refusable
  |> result.replace(Nil)
}

/// Whether a card added to a running plan runs, as the conversation that the
/// plan reports to is set. `not_above` has refused a writer that asks more.
fn grows(call: Call, owner: String, project: String) -> Result(Bool, Problem) {
  use origin <- result.try(
    task_stuck.origin_of(call.tx, call.board, project)
    |> task_answer.refusable,
  )
  person_calls.lets(
    call.context,
    call.tx,
    owner,
    option.unwrap(origin, call.grant.session_id),
    person_autonomy.Grow,
  )
  |> result.replace_error(Refused(tasks.TryAgain))
}

fn progress(call: Call, task: String) -> Result(task_plans.Progress, Problem) {
  task_plans.lock_progress(call.tx, call.board, task)
  |> task_answer.refusable
}

/// The one rule of every change the agent makes: the card has never started.
/// Only `cancel` also takes a failed one.
fn untried(call: Call, task: String) -> Result(Nil, Problem) {
  use found <- result.try(progress(call, task))
  require(found == task_plans.Untried)
}

fn require(allowed: Bool) -> Result(Nil, Problem) {
  use <- bool.guard(!allowed, Error(Refused(tasks.NotAllowed)))
  Ok(Nil)
}

pub fn relink(
  call: Call,
  owner: String,
  task: String,
  waits_for: List(String),
  add: Bool,
) -> Result(Nil, Problem) {
  use <- bool.guard(waits_for == [], invalid("waits_for"))
  use _ <- result.try(untried(call, task))
  // What it waits for hands it its results.
  use _ <- result.try(case add {
    True -> not_above(call, owner, task)
    False -> Ok(Nil)
  })
  list.try_each(waits_for, fn(parent) {
    case add {
      True ->
        tasks.link(call.store, call.board, parent, task)
        |> task_answer.refusable
      False -> remove(call, parent, task)
    }
  })
}

/// What waits for a failed card leaves it only when the card is dropped for a
/// replacement.
fn remove(
  call: Call,
  parent: String,
  task: String,
) -> Result(tasks.Outcome, Problem) {
  use found <- result.try(progress(call, parent))
  use _ <- result.try(require(
    found != task_plans.Failed && found != task_plans.Cancelled,
  ))
  tasks.unlink(call.store, call.board, parent, task)
  |> task_answer.refusable
}

pub fn edit(
  call: Call,
  owner: String,
  task: String,
  title: String,
  body: String,
) -> Result(Nil, Problem) {
  // A body that the model left out would erase the goal of the card.
  use <- bool.guard(string.trim(body) == "", invalid("body"))
  use _ <- result.try(untried(call, task))
  use _ <- result.try(not_above(call, owner, task))
  task_comments.edit(
    call.tx,
    call.board,
    task,
    owner,
    work.derived(call, "edit", [task]),
    title,
    body,
    fn(_, _, _, _) {
      case task_evidence.required(body) {
        True -> Error(tasks.Invalid("evidence_review"))
        False -> Ok(Nil)
      }
    },
  )
  |> task_answer.refusable
  |> result.replace(Nil)
}

/// Cancels a card that has not started. What waited for it no longer does. A
/// failed card that something waits for needs a replacement, linked first. A
/// repeat changes nothing.
pub fn cancel(
  call: Call,
  task: String,
  replacement: Option(String),
) -> Result(Nil, Problem) {
  use found <- result.try(progress(call, task))
  use waiting <- result.try(
    tasks.waiting_for(call.store, call.board, task) |> task_answer.refusable,
  )
  // Nothing waits any more: an earlier call has done it all, whatever has
  // become of its replacement since.
  use <- bool.guard(found == task_plans.Cancelled && waiting == [], Ok(Nil))
  // A person cancelled it and others still wait: only a replacement frees them.
  use <- bool.guard(
    found == task_plans.Cancelled && replacement == None,
    Ok(Nil),
  )
  use _ <- result.try(require(
    found == task_plans.Untried
    || found == task_plans.Failed
    || found == task_plans.Cancelled,
  ))
  use _ <- result.try(list.try_each(waiting, untried(call, _)))
  use _ <- result.try(case replacement {
    Some(other) -> replaces(call, other, task, waiting)
    None ->
      case found == task_plans.Failed && waiting != [] {
        True -> invalid("replacement")
        False -> Ok(Nil)
      }
  })
  // Cancelled first: only then may a part leave its project.
  use _ <- result.try(
    tasks.cancel(call.store, call.board, task) |> task_answer.refusable,
  )
  list.try_each(waiting, fn(child) {
    tasks.unlink(call.store, call.board, task, child)
    |> task_answer.refusable
  })
}

/// Work that is still to be done, and that everything that waits already waits
/// for: nothing starts earlier for the exchange.
fn replaces(
  call: Call,
  other: String,
  task: String,
  waiting: List(String),
) -> Result(Nil, Problem) {
  use found <- result.try(progress(call, other))
  use _ <- result.try(require(
    other != task
    && found != task_plans.Finished
    && found != task_plans.Cancelled,
  ))
  list.try_each(waiting, fn(child) {
    use waits <- result.try(work.get(call, child))
    require(list.contains(waits.parents, other))
  })
}
