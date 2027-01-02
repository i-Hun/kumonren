//// What the limits of the team, of a card and of the cards that led to it do to
//// the card itself: a person accepts the result. It is looked at when the result
//// is there, so a limit set while the card was queued or ran counts, and one
//// that was taken away does not.

import autonomy_ceiling
import gleam/bool
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import hub/autonomy
import hub/card_policy
import hub/ceiling
import hub/context.{Context}
import hub/team_board/shared.{type Board, type Problem}
import person_autonomy.{type Level, AskMe, Unlimited}
import pog
import storage
import task_acceptance
import task_assignments
import tasks

/// Each of these cards at the limit that holds for the calls of its run.
fn levels(
  board: Board,
  cards: List(String),
) -> Result(fn(String) -> Level, tasks.Refusal) {
  ceiling.of_results(board.context.database, shared.id(board), cards)
  |> result.replace_error(tasks.TryAgain)
}

/// The end of a card and the limits it is decided by are one transaction: a
/// limit that is being set waits for it, or it for the limit.
pub fn held(
  board: Board,
  end: fn(Board) -> Result(done, tasks.Refusal),
) -> Result(done, tasks.Refusal) {
  use tx <- storage.transaction(board.context.database, tasks.failure)
  use Nil <- result.try(
    autonomy_ceiling.hold(tx, shared.id(board))
    |> result.map_error(tasks.failure),
  )
  end(within(board, tx))
}

/// The same board inside this transaction.
pub fn within(board: Board, tx: pog.Connection) -> Board {
  let store = task_acceptance.within(board.store, tx)
  let context = Context(..board.context, database: tx)
  shared.Board(..board, context:, store:)
}

/// Whether a limit holds for the card.
pub fn needs_person(
  board: Board,
  task: tasks.Task,
) -> Result(Bool, tasks.Refusal) {
  use level <- result.map(levels(board, [task.task_id]))
  level(task.task_id) != Unlimited
}

/// The card of the agent as it ends: under a limit a person accepts it.
pub fn ending(
  board: Board,
  task: tasks.Task,
) -> Result(tasks.Task, tasks.Refusal) {
  use <- bool.guard(!open(task), Ok(task))
  use needs <- result.try(needs_person(board, task))
  use <- bool.guard(!needs, Ok(task))
  task_acceptance.require_person(
    board.context.database,
    shared.id(board),
    task.task_id,
  )
  |> result.replace(accepted_by_person(task))
}

/// The cards as their limits will end them.
pub fn shown(
  board: Board,
  found: List(tasks.Task),
) -> Result(List(tasks.Task), Problem) {
  let ids =
    list.filter(found, open) |> list.map(fn(task: tasks.Task) { task.task_id })
  use <- bool.guard(ids == [], Ok(found))
  use level <- result.map(levels(board, ids) |> shared.refusable)
  use task <- list.map(found)
  case open(task) && level(task.task_id) != Unlimited {
    True -> accepted_by_person(task)
    False -> task
  }
}

fn accepted_by_person(task: tasks.Task) -> tasks.Task {
  tasks.Task(..task, acceptance: task_assignments.needs_review)
}

/// A card of the agent that would end without a person.
fn open(task: tasks.Task) -> Bool {
  task.assignee == Some(shared.agent)
  && task.acceptance == task_assignments.no_review
  && case task.status {
    tasks.Todo | tasks.Ready | tasks.Running | tasks.Blocked -> True
    tasks.Review | tasks.Done | tasks.Cancelled -> False
  }
}

/// The limits that meet in this card, for the page that shows it, with the one
/// that holds and what its run asks about.
pub fn fields(board: Board, task_id: String) -> Result(Json, Problem) {
  let context = board.context
  let db = context.database
  let id = shared.id(board)
  let unread = shared.Refused(tasks.TryAgain)
  use limits <- result.try(
    autonomy_ceiling.of_board(db, id) |> result.replace_error(unread),
  )
  use resolved <- result.map(case board.owner {
    Some(owner) ->
      card_policy.of(context, db, owner, task_id)
      |> result.replace_error(unread)
    None ->
      ceiling.of_cards(context, db, id, [task_id])
      |> result.map(card_policy.unlimited)
      |> result.replace_error(unread)
  })
  let asks =
    list.filter(person_autonomy.aspects, fn(aspect) {
      person_autonomy.value(resolved, aspect) == AskMe
    })
  json.object([
    #("installation", level(autonomy.ceiling(context.autonomy))),
    #("team", optional(limits.board)),
    #("card", optional(autonomy_ceiling.of_task(limits, task_id))),
    #("effective", level(person_autonomy.held_to(resolved))),
    #(
      "asks",
      json.array(asks, fn(aspect) {
        json.string(person_autonomy.aspect_id(aspect))
      }),
    ),
  ])
}

pub fn level(level: Level) -> Json {
  json.string(person_autonomy.level_word(level))
}

/// Null for no limit.
pub fn optional(limit: Level) -> Json {
  case limit {
    Unlimited -> json.null()
    person_autonomy.CriticalOnly
    | person_autonomy.ReversibleOnly
    | person_autonomy.ReadOnly -> level(limit)
  }
}
