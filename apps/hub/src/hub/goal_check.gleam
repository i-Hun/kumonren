//// The check command of a goal between the hub and an engine: the claim of the
//// turn of a cycle names it, and `finish` of the turn brings what it gave. The
//// engine runs it outside the model.

import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/json.{type Json}
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/context.{type Context}
import hub/reply
import hub/stalls
import hub/task_delivery
import hub/team_board/shared
import identity
import rights.{type SessionRight}
import session_task
import sessions
import task_goals
import tasks
import wisp.{type Response}

/// The longest that the command may run.
const timeout_seconds = stalls.command_seconds

/// The fields that the claim of this turn adds: none unless it is the turn of a
/// cycle of a goal with a command.
pub fn of_claim(
  context: Context,
  session_id: String,
  turn_id: String,
  claim_number: Int,
  right: SessionRight,
  next: fn(List(#(String, Json))) -> Response,
) -> Response {
  case command(context, session_id, turn_id, claim_number, right) {
    Error(_) -> reply.problem("try_again", 503)
    Ok(None) -> next([])
    Ok(Some(command)) -> {
      let personal = case right.team {
        None -> [#("blocked_prefix", json.bool(True))]
        Some(_) -> []
      }
      next([
        #(
          "check",
          json.object([
            #("command", json.string(command)),
            #("timeout_seconds", json.int(timeout_seconds)),
            #("precheck", json.bool(True)),
            ..personal
          ]),
        ),
      ])
    }
  }
}

fn command(
  context: Context,
  session_id: String,
  turn_id: String,
  claim_number: Int,
  right: SessionRight,
) -> Result(Option(String), shared.Problem) {
  let goals = shared.goals(context)
  use latest <- result.try(
    task_goals.latest_in(goals, session_id) |> shared.refusable,
  )
  case latest {
    None -> Ok(None)
    Some(#(key, sequence)) -> {
      let board = case right.team {
        Some(team) -> team
        None -> "person/" <> right.person
      }
      use ours <- result.try(case sequence {
        Some(sent) if key.cycle_no > 1 -> {
          use reason <- result.try_recover(task_delivery.resume_cycle(
            context.database,
            board,
            key,
            right.person,
            session_id,
            turn_id,
            claim_number,
            sent,
          ))
          // A new attempt can supersede the cycle while its turn is queued.
          case
            reason == shared.Refused(tasks.NotAllowed)
            || reason == shared.Refused(tasks.UnknownTask)
          {
            True -> Ok(False)
            False -> Error(reason)
          }
        }
        _ if key.cycle_no > 1 -> Ok(False)
        _ -> {
          // The first turn can be claimed before start records its receipt.
          use opening <- result.map(
            session_task.opening(context.database, session_id, 1)
            |> result.map_error(task_delivery.failed)
            |> shared.refusable,
          )
          opening == Some(turn_id)
        }
      })
      use <- bool.guard(!ours, Ok(None))
      use plan <- result.map(
        task_goals.plan(goals, key.task_id) |> shared.refusable,
      )
      use goal <- option.then(plan.goal)
      case goal.check {
        task_goals.Command(command) -> Some(command)
        task_goals.Judge -> None
      }
    }
  }
}

/// The `check` of a `finish` body.
pub fn reported(
  next: fn(Option(task_goals.CommandResult)) -> Decoder(a),
) -> Decoder(a) {
  let result = {
    use exit_code <- decode.field("exit_code", decode.int)
    use output <- decode.field("output", decode.string)
    decode.success(task_goals.CommandResult(exit_code:, output:))
  }
  decode.optional_field("check", None, decode.optional(result), next)
}

/// Kept before the turn ends, and only from the engine that still holds it.
/// Every `finish` of that engine replaces what an earlier one brought, also with
/// nothing: a refused `finish` must not pass a later one.
pub fn keep(
  context: Context,
  grant: identity.Grant,
  check: Option(task_goals.CommandResult),
  next: fn() -> Response,
) -> Response {
  let held =
    sessions.renew_claim(
      context.turns,
      turn_id: grant.turn_id,
      claim_number: grant.claim_number,
      lease_seconds: context.claim_seconds,
    )
  case held {
    // Without the claim nothing is kept, and the end of the turn says why.
    Error(refusal) ->
      case refusal == sessions.TryAgain {
        True -> reply.problem("try_again", 503)
        False -> next()
      }
    Ok(Nil) ->
      case
        task_goals.save_command(
          task_goals.postgres(context.database),
          grant.turn_id,
          check,
        )
      {
        Ok(Nil) -> next()
        Error(_) -> reply.problem("try_again", 503)
      }
  }
}
