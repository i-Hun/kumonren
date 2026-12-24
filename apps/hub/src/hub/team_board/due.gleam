//// Starts the cards whose deferred start is due, as the member who scheduled
//// it, if that member may still start them.

import audit
import gleam/list
import gleam/option.{Some}
import gleam/result
import gleam/string
import gleam/time/timestamp
import hub/context.{type Context}
import hub/team_board/shared.{type Problem}
import hub/team_board/start
import people
import rights
import task_goals.{type Due}
import tasks
import wisp

pub fn pass(context: Context) -> Nil {
  let #(now, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  case task_goals.due(shared.goals(context), now:) {
    Ok(found) ->
      list.each(found, fn(due) {
        case run(context, due) {
          Ok(Nil) -> Nil
          Error(problem) ->
            wisp.log_warning(
              "card not started: "
              <> due.task_id
              <> ": "
              <> string.inspect(problem),
            )
        }
      })
    Error(refusal) ->
      wisp.log_warning("starts not read: " <> string.inspect(refusal))
  }
}

fn run(context: Context, due: Due) -> Result(Nil, Problem) {
  case due.board_id {
    "team/" <> team -> {
      let board = shared.new(context, team, audit.Person(due.by))
      let goals = shared.goals(context)
      let refuse = fn(note) {
        task_goals.unschedule(goals, due.task_id, note:) |> shared.refusable
      }
      use task <- result.try(shared.get(board, due.task_id))
      // A Stop may have removed the schedule since it was listed.
      use plan <- result.try(
        task_goals.plan(goals, due.task_id) |> shared.refusable,
      )
      let still = plan.start == Some(task_goals.Start(due.at, due.by))
      case still && task.status == tasks.Ready {
        False -> Ok(Nil)
        True ->
          case task.assignee == Some(shared.agent), allowed(context, due) {
            False, _ -> refuse("the card is not for the agent any more")
            True, Ok(False) -> Ok(Nil)
            True, Error(Nil) -> refuse("the member may not start it any more")
            True, Ok(True) ->
              case start.run(board, due.by, task, task.claim_no) {
                Ok(_) -> refuse("")
                Error(shared.NoSandbox) -> refuse("there is no sandbox")
                Error(shared.ConversationUsed) ->
                  refuse("its conversation was used")
                Error(shared.Refused(..) as problem)
                | Error(shared.Turn(..) as problem)
                | Error(shared.Members(..) as problem)
                | Error(shared.NotAssignee as problem) -> Error(problem)
              }
          }
      }
    }
    _ -> Ok(Nil)
  }
}

/// `Ok(False)` asks to look again later, `Error` refuses.
fn allowed(context: Context, due: Due) -> Result(Bool, Nil) {
  case context.may_start(due.by) {
    Ok(people.MayStart) ->
      case context.conversations.may_use(due.by, due.board_id) {
        Ok(Nil) -> Ok(True)
        Error(rights.TryAgain) -> Ok(False)
        Error(rights.Invalid(..))
        | Error(rights.NotFound)
        | Error(rights.Denied)
        | Error(rights.TeamExists)
        | Error(rights.RoleChanged)
        | Error(rights.LastAdministrator)
        | Error(rights.AdministratorExists)
        | Error(rights.Failed(..)) -> Error(Nil)
      }
    Ok(people.AskAgain) | Ok(people.NoAnswer(..)) -> Ok(False)
    Error(people.TryAgain(..)) -> Ok(False)
    Error(people.NotSignedIn)
    | Error(people.AttemptRefused)
    | Error(people.ProviderRefused(..))
    | Error(people.PersonDisabled)
    | Error(people.UnknownPerson)
    | Error(people.LocalUser)
    | Error(people.Failed(..)) -> Error(Nil)
  }
}
