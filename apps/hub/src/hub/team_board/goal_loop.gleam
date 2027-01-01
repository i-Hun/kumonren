//// Runs the goals of the cards of the agent and the deferred starts. It checks
//// the result of each cycle, sends the gaps into the same conversation and ends
//// the card when the check passes or a limit is reached. Every step is safe to
//// repeat and to run in several hubs. It is not on the HTTP path, because a
//// judge is slow.

import audit
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/otp/supervision
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/team_board/attempt_turn
import hub/team_board/due
import hub/team_board/goal_cycle
import hub/team_board/goal_verdict.{type Run, Run}
import hub/team_board/shared.{type Problem, Agent, Person}
import hub/web_providers
import sessions
import task_assignments
import task_goals
import tasks
import wisp

const every_ms = 2000

pub fn supervised(context: Context) -> supervision.ChildSpecification(Nil) {
  supervision.worker(fn() { start(context, period_ms: every_ms) })
}

pub fn start(
  context: Context,
  period_ms period_ms: Int,
) -> actor.StartResult(Nil) {
  actor.new_with_initialiser(1000, fn(tick: Subject(Nil)) {
    process.send_after(tick, period_ms, Nil)
    actor.initialised(tick) |> Ok
  })
  |> actor.on_message(fn(tick, _) {
    web_providers.pass(context, "goals not run", pass)
    process.send_after(tick, period_ms, Nil)
    actor.continue(tick)
  })
  |> actor.start
}

/// Starts what is due, then looks at the running goals of all boards.
pub fn pass(context: Context) -> Nil {
  due.pass(context)
  let store = context.board_store(audit.Engine)
  let found =
    task_assignments.running(
      store,
      assignee: shared.agent,
      lease_seconds: shared.lease_seconds,
      goals: True,
    )
  case found {
    Ok(found) -> {
      use #(board_id, task_id, _) <- list.each(found)
      case board_id {
        "team/" <> team ->
          report(
            task_id,
            look(shared.new(context, team, audit.Engine), task_id),
          )
        "person/" <> owner ->
          report(
            task_id,
            look(shared.personal(context, owner, audit.Engine), task_id),
          )
        _ -> Nil
      }
    }
    Error(refusal) ->
      wisp.log_warning("goals not run: " <> string.inspect(refusal))
  }
}

fn look(board: shared.Board, task_id: String) -> Result(Nil, Problem) {
  let goals = shared.goals(board.context)
  use task <- result.try(shared.get(board, task_id))
  use plan <- result.try(task_goals.plan(goals, task_id) |> shared.refusable)
  case plan.goal {
    Some(goal) if task.status == tasks.Running -> {
      use run <- result.try(run(board, task, goal))
      case run {
        Some(run) -> goal_cycle.step(run)
        None -> Ok(Nil)
      }
    }
    Some(_) | None -> Ok(Nil)
  }
}

/// The attempt of the agent with its conversation and cycles, none before it has
/// one.
fn run(
  board: shared.Board,
  task: tasks.Task,
  goal: task_goals.Goal,
) -> Result(Option(Run), Problem) {
  use attempts <- result.try(shared.attempts(board, task.task_id))
  case list.last(attempts) {
    Ok(attempt) -> attempt_run(board, task, goal, attempt)
    Error(Nil) -> Ok(None)
  }
}

fn attempt_run(
  board: shared.Board,
  task: tasks.Task,
  goal: task_goals.Goal,
  attempt: task_assignments.Attempted,
) -> Result(Option(Run), Problem) {
  case shared.worker(attempt) {
    Person(..) -> Ok(None)
    Agent(person:, origin:) -> {
      let name = shared.conversation_name(origin, task.task_id)
      use found <- result.try(attempt_turn.turn(
        board,
        person,
        origin,
        task.task_id,
      ))
      // The turn of a cycle that is not sent yet is found by its conversation.
      use session_id <- result.try(case found {
        Some(#(session_id, _)) -> Ok(Some(session_id))
        None -> shared.conversation(board, person, origin, task.task_id)
      })
      case session_id {
        None -> Ok(None)
        Some(session_id) -> {
          use cycles <- result.map(
            task_goals.cycles(shared.goals(board.context), task.task_id)
            |> shared.refusable,
          )
          Some(Run(
            board:,
            task:,
            goal:,
            attempt:,
            person:,
            origin:,
            name:,
            session_id:,
            cycles: list.filter(cycles, fn(cycle) {
              cycle.key.claim_no == origin
            }),
          ))
        }
      }
    }
  }
}

fn report(task_id: String, outcome: Result(Nil, Problem)) -> Nil {
  case outcome {
    Ok(Nil) -> Nil
    Error(problem) -> {
      // Somebody else moved the task between the read and the write.
      let moved = [
        shared.Refused(tasks.StaleClaim),
        shared.Refused(tasks.NotAllowed),
        // A private turn took the conversation under another model. Wait
        // for it to end before trying the pending cycle again.
        shared.Turn(sessions.OtherModel),
      ]
      case list.contains(moved, problem) {
        True -> Nil
        False ->
          wisp.log_warning(
            "goal not run: " <> task_id <> ": " <> string.inspect(problem),
          )
      }
    }
  }
}
