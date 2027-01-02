//// Private work without a browser: the card owns the opening, not the chat.

import audit
import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/card_model
import hub/context.{type Context}
import hub/team_board/card_actions
import hub/team_board/declared
import hub/team_board/part_run
import hub/team_board/review_notice
import hub/team_board/review_policy
import hub/team_board/shared.{type Board, type Problem}
import hub/team_board/start
import hub/trigger_loop
import sessions
import storage
import task_personal.{type Candidate}
import task_plans
import task_threads.{type Run}
import tasks
import wisp

/// Failures that a card does not try again, also when its turn did nothing.
const same_again = [
  "model_unavailable", "model_not_selected", "model_no_answer", "model_mismatch",
  "model_not_allowed", "model_declined", "turn_limit_reached",
  "turn_request_limit_reached", "person_limit_reached", "team_limit_reached",
  "key_limit_reached", "budget_exhausted", "context_too_large",
  "context_overflow", "output_limit_reached", "answer_refused", "empty_answer",
  "journal_refused", "images_not_allowed", "invalid_input",
]

/// Assignment keeps the card locked until this outer transaction commits.
/// Changing an inherited setting also locks every inheriting card.
pub fn assign_confirmed(
  board: Board,
  owner: String,
  id: String,
  model: String,
  assign: fn(tasks.Store) -> Result(tasks.Outcome, Problem),
) -> Result(tasks.Outcome, Problem) {
  use tx <- storage.transaction(board.context.database, fn(error) {
    shared.Refused(tasks.failure(error))
  })
  let store = tasks.postgres_recorded(tx, audit.Person(owner))
  use outcome <- result.try(assign(store))
  use <- bool.guard(outcome == tasks.Repeated, Ok(outcome))
  use current <- result.try(
    tasks.get(store, shared.id(board), id) |> shared.refusable,
  )
  use <- bool.guard(current.model != Some(model), Error(shared.ModelChanged))
  Ok(outcome)
}

/// What a person's cancel of a card lets go. What waits for a part of a
/// project keeps waiting: it has no replacement yet.
pub fn released_by_cancel(
  board: Board,
  task: String,
) -> Result(List(String), Problem) {
  use waiting <- result.try(
    tasks.waiting_for(board.store, shared.id(board), task) |> shared.refusable,
  )
  use found <- result.map(
    task_plans.membership(board.context.database, shared.id(board), task)
    |> shared.refusable,
  )
  case found {
    Some(plan) if plan.project != task -> []
    Some(_) | None -> waiting
  }
}

pub fn dispatch(context: Context) -> Nil {
  case task_personal.dispatchable(context.database) {
    Error(reason) ->
      wisp.log_warning("private cards not read: " <> string.inspect(reason))
    Ok(found) -> {
      use candidate <- list.each(part_run.ordinary(context, found))
      case candidate.board_id {
        "person/" <> owner -> {
          let board = shared.personal(context, owner, audit.Engine)
          case launch(board, owner, candidate) {
            Ok(Nil) -> Nil
            Error(problem) -> {
              use <- bool.guard(
                problem == shared.Refused(tasks.StaleClaim)
                  || problem == shared.Refused(tasks.UnknownTask),
                Nil,
              )
              wisp.log_warning(
                "personal card not started: " <> string.inspect(problem),
              )
            }
          }
        }
        _ -> Nil
      }
    }
  }
}

fn launch(
  board: Board,
  owner: String,
  candidate: Candidate,
) -> Result(Nil, Problem) {
  use task <- result.try(shared.get(board, candidate.task_id))
  let resume = candidate.status == "running"
  use <- bool.guard(
    task.claim_no != candidate.claim_no
      || task.assignee != Some(shared.agent)
      || case resume {
      True -> task.status != tasks.Running
      False -> task.status != tasks.Ready
    },
    Ok(Nil),
  )
  use <- bool.lazy_guard(resume && task.agent_review, fn() {
    use reason <- result.try(review_policy.running_limit(board, task))
    case reason {
      Some(note) -> block(board, task, note, review_notice.of(note))
      None -> launch_allowed(board, owner, task, resume)
    }
  })
  use <- bool.guard(
    trigger_loop.may_start(board.context, owner) != Ok(Nil),
    Ok(Nil),
  )
  launch_allowed(board, owner, task, resume)
}

fn launch_allowed(
  board: Board,
  owner: String,
  task: tasks.Task,
  resume: Bool,
) -> Result(Nil, Problem) {
  let seen = case resume {
    True -> task.claim_no - 1
    False -> task.claim_no
  }
  let launched = {
    use _ <- result.try(
      card_model.require(board.context, task.model)
      |> result.map_error(shared.Turn),
    )
    start.run(board, owner, task, seen)
  }
  use <- bool.guard(
    launched == Error(shared.Turn(sessions.TryAgain))
      || launched == Error(shared.Refused(tasks.TryAgain)),
    Ok(Nil),
  )
  case launched {
    Ok(_) -> Ok(Nil)
    Error(shared.Turn(reason))
      if reason == sessions.ModelUnavailable
      || reason == sessions.ModelNotSelected
    ->
      case resume {
        False -> Ok(Nil)
        True ->
          failed(
            board,
            task.task_id,
            task.claim_no,
            task_personal.CannotStart,
            card_model.note(task.model),
            Some(card_model.notice(task.model)),
          )
      }
    Error(shared.NoSandbox) if !resume -> Ok(Nil)
    Error(shared.ConversationUsed) ->
      failed(
        board,
        task.task_id,
        seen + 1,
        task_personal.OpeningFailed,
        "The card conversation was already in use.",
        Some(tasks.ConversationUsed),
      )
    Error(shared.Turn(_))
    | Error(shared.NoSandbox)
    | Error(shared.Members(_)) ->
      failed(
        board,
        task.task_id,
        seen + 1,
        task_personal.OpeningFailed,
        "Could not open the card conversation.",
        Some(tasks.ConversationNotOpened),
      )
    Error(shared.ModelChanged as problem)
    | Error(shared.NotAssignee as problem)
    | Error(shared.Refused(..) as problem) -> Error(problem)
  }
}

fn failed(
  board: Board,
  task: String,
  revision: Int,
  failure: task_personal.Failure,
  reason: String,
  notice: Option(tasks.SystemNotice),
) -> Result(Nil, Problem) {
  task_personal.failed(
    board.context.database,
    shared.id(board),
    task,
    revision,
    failure,
    reason,
    notice,
  )
  |> shared.refusable
}

fn block(
  board: Board,
  task: tasks.Task,
  reason: String,
  notice: Option(tasks.SystemNotice),
) -> Result(Nil, Problem) {
  tasks.block_noticed(
    board.store,
    shared.id(board),
    task.task_id,
    task.claim_no,
    tasks.NeedsInput,
    reason,
    notice,
  )
  |> shared.refusable
  |> result.replace(Nil)
}

pub fn missing(board: Board, task: tasks.Task) -> Result(Nil, Problem) {
  use opening <- result.try(
    task_personal.opening(
      board.context.database,
      shared.id(board),
      task.task_id,
      task.claim_no,
    )
    |> shared.refusable,
  )
  case opening {
    task_personal.Erased ->
      failed(
        board,
        task.task_id,
        task.claim_no,
        task_personal.ConversationDeleted,
        "The card conversation was deleted.",
        Some(tasks.ConversationDeleted),
      )
    task_personal.Unsent | task_personal.Bound(..) -> Ok(Nil)
  }
}

pub fn follow(
  board: Board,
  task: tasks.Task,
  run: Run,
  state: sessions.State,
  finish: fn(String) -> Result(Nil, Problem),
) -> Result(Nil, Problem) {
  use _ <- result.try(
    task_personal.renew(board.context.database, run, shared.lease_seconds)
    |> shared.refusable,
  )
  case state {
    sessions.Done(stored, _) -> {
      use declared <- result.try(declared.block(board, run.task, run.turn_id))
      case declared {
        Some(reason) -> block(board, task, reason, None)
        None ->
          case declared.fallback(stored) {
            Some(#(reason, notice)) -> block(board, task, reason, notice)
            None -> finish(stored)
          }
      }
    }
    // A new attempt starts from the beginning: it would run the completed tool
    // calls again, and a limit or a refusal would only come again. The blocked
    // card goes to whoever decides about it, with what it did.
    sessions.Failed(code) -> {
      use done <- result.try(card_actions.done(board.context, run.session_id))
      let acted = done != Some([])
      case acted || list.contains(same_again, code) {
        True ->
          card_model.block_failed(
            board.store,
            shared.id(board),
            task.task_id,
            task.claim_no,
            code,
            task.model,
            acted:,
          )
          |> shared.refusable
          |> result.replace(Nil)
        False ->
          failed(
            board,
            task.task_id,
            task.claim_no,
            task_personal.TurnFailed(run.session_id, run.turn_id),
            code,
            None,
          )
      }
    }
    sessions.Stopped ->
      stop(board.store, shared.id(board), task.task_id, task.claim_no)
      |> shared.refusable
      |> result.replace(Nil)
    sessions.Running | sessions.Stopping | sessions.Waiting -> Ok(Nil)
  }
}

/// The card stays where its run was stopped until its owner starts it again.
pub fn stop(
  store: tasks.Store,
  board: String,
  task: String,
  claim_no: Int,
) -> Result(tasks.Outcome, tasks.Refusal) {
  let note = "The card run was stopped."
  let notice = Some(tasks.RunStopped)
  tasks.block_noticed(
    store,
    board,
    task,
    claim_no,
    tasks.NeedsInput,
    note,
    notice,
  )
}

/// A crash can leave the card cancelled before the session received its stop.
pub fn stop_cancelled(context: Context) -> Nil {
  case task_personal.pending_stops(context.database) {
    Error(reason) ->
      wisp.log_warning("cancelled cards not read: " <> string.inspect(reason))
    Ok(stops) -> {
      use stop <- list.each(stops)
      let stopped =
        sessions.stop_turn(context.turns, stop.session_id, stop.turn_id)
      let settled = case stopped {
        Ok(_) -> True
        Error(reason) ->
          reason == sessions.TurnFinished || reason == sessions.UnknownTurn
      }
      case settled {
        False ->
          wisp.log_warning("card turn not stopped: " <> string.inspect(stopped))
        True ->
          case task_personal.stopped(context.database, stop) {
            Ok(Nil) -> Nil
            Error(reason) ->
              wisp.log_warning(
                "card stop not recorded: " <> string.inspect(reason),
              )
          }
      }
    }
  }
}
