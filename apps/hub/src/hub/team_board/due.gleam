//// Starts the cards whose deferred start is due, as the member who scheduled
//// it, if that member may still start them.

import audit
import gleam/bool
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/time/timestamp
import hub/card_history
import hub/card_model
import hub/context.{type Context}
import hub/team_board/attempt_turn
import hub/team_board/personal
import hub/team_board/shared.{type Problem}
import hub/team_board/start
import people
import rights
import sessions
import task_goals.{type Due}
import tasks
import wisp

/// Try each start that is due once, leaving transient failures for a later pass.
pub fn pass(context: Context) -> Nil {
  personal.dispatch(context)
  let #(now, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  let goals = shared.goals(context)
  case task_goals.due(goals, now:) {
    Ok(found) ->
      list.each(found, fn(due) {
        // Kept on the card, which then waits behind the others.
        let later = fn(note) {
          case task_goals.defer(goals, due.task_id, note:, now:) {
            Ok(Nil) -> Nil
            Error(refusal) ->
              wisp.log_warning("start not kept: " <> string.inspect(refusal))
          }
        }
        case run(context, due) {
          Ok(Done) -> Nil
          Ok(Later) ->
            later("the member could not be checked, it is tried again")
          Error(problem) -> {
            wisp.log_warning(
              "card not started: "
              <> due.task_id
              <> ": "
              <> string.inspect(problem),
            )
            later(why(problem))
          }
        }
      })
    Error(refusal) ->
      wisp.log_warning("starts not read: " <> string.inspect(refusal))
  }
}

type Looked {
  Done
  Later
}

fn why(problem: Problem) -> String {
  let what = case problem {
    shared.Turn(..) -> "the message was not accepted"
    shared.Members(..) -> "the conversation is not available"
    shared.Refused(..) -> "the card could not be claimed"
    shared.NotAssignee -> "the card is not theirs to start"
    shared.NoSandbox -> "there is no sandbox"
    shared.ModelChanged -> "the model changed"
    shared.ConversationUsed -> "its conversation was used"
  }
  what <> ", it is tried again"
}

fn run(context: Context, due: Due) -> Result(Looked, Problem) {
  case due.board_id {
    "team/" <> team -> {
      let board = shared.new(context, team, audit.Person(due.by))
      let goals = shared.goals(context)
      let end = fn(note) {
        task_goals.unschedule(goals, due.task_id, note:)
        |> shared.refusable
        |> result.replace(Done)
      }
      use task <- result.try(shared.get(board, due.task_id))
      // A Stop may have removed the schedule since it was listed.
      use plan <- result.try(
        task_goals.plan(goals, due.task_id) |> shared.refusable,
      )
      let still = plan.start == Some(task_goals.Start(due.at, due.by))
      let ready = task.status == tasks.Ready && task.claim_no == due.claim_no
      // Claimed for this schedule by a hub that did not finish the start.
      let half =
        task.status == tasks.Running && task.claim_no == due.claim_no + 1
      use <- bool.guard(!still || !{ ready || half }, Ok(Done))
      use begun <- result.try(case half {
        True -> begun(board, due)
        False -> Ok(False)
      })
      use <- bool.lazy_guard(begun, fn() { end("") })
      // Without a message there is nothing to work: the card is ready again.
      let refuse = fn(note) {
        use _ <- result.try(case half {
          True ->
            tasks.release(
              board.store,
              board_id: due.board_id,
              task_id: due.task_id,
              claim_no: task.claim_no,
            )
            |> shared.refusable
            |> result.replace(Nil)
          False -> Ok(Nil)
        })
        end(note)
      }
      use <- bool.lazy_guard(task.assignee != Some(shared.agent), fn() {
        refuse("the card is not for the agent any more")
      })
      case permission(context, due.by, due.board_id) {
        Unknown -> Ok(Later)
        Denied -> refuse("the member may not start it any more")
        Allowed ->
          case start.scheduled(board, task, due) {
            Ok(_) -> {
              card_history.started_on_time(board, due.task_id, due.by)
              end("")
            }
            Error(shared.NoSandbox) -> refuse("there is no sandbox")
            Error(shared.Turn(sessions.ModelNotSelected))
            | Error(shared.Turn(sessions.ModelUnavailable)) ->
              refuse(card_model.note(task.model))
            // The refused attempt was blocked and its schedule removed.
            Error(shared.Turn(sessions.AgentQuarantined)) -> Ok(Done)
            // The start has released the card itself.
            Error(shared.ConversationUsed) -> end("its conversation was used")
            Error(shared.Refused(..) as problem)
            | Error(shared.Turn(..) as problem)
            | Error(shared.Members(..) as problem)
            | Error(shared.ModelChanged as problem)
            | Error(shared.NotAssignee as problem) -> Error(problem)
          }
      }
    }
    _ -> Ok(Done)
  }
}

/// Whether the claimed attempt needs no start: its message is there, or somebody
/// else made it.
fn begun(board: shared.Board, due: Due) -> Result(Bool, Problem) {
  let origin = due.claim_no + 1
  use attempts <- result.try(shared.attempts(board, due.task_id))
  let ours =
    list.any(attempts, fn(attempt) {
      attempt.claim_no == origin
      && attempt.worker_id == shared.agent <> "/" <> due.by
    })
  use <- bool.guard(!ours, Ok(True))
  use found <- result.map(attempt_turn.turn(board, due.by, origin, due.task_id))
  found != None
}

pub type Permission {
  Allowed
  Denied
  Unknown
}

/// An unanswered membership check is not a refusal.
pub fn permission(
  context: Context,
  person: String,
  board_id: String,
) -> Permission {
  case context.may_start(person) {
    Ok(people.MayStart) -> {
      // A personal board has no membership: it is its owner's or nobody's.
      let member = case board_id {
        "person/" <> owner if owner == person -> Ok(Nil)
        _ -> context.conversations.may_use(person, board_id)
      }
      case member {
        Ok(Nil) -> Allowed
        Error(rights.TryAgain) -> Unknown
        Error(rights.Invalid(..))
        | Error(rights.NotFound)
        | Error(rights.Denied)
        | Error(rights.TeamExists)
        | Error(rights.RoleChanged)
        | Error(rights.LastAdministrator)
        | Error(rights.AdministratorExists)
        | Error(rights.Failed(..)) -> Denied
      }
    }
    Ok(people.AskAgain) | Ok(people.NoAnswer(..)) -> Unknown
    Error(people.TryAgain(..)) -> Unknown
    Error(people.NotSignedIn)
    | Error(people.AttemptRefused)
    | Error(people.ProviderRefused(..))
    | Error(people.AwaitingApproval)
    | Error(people.PersonDisabled)
    | Error(people.UnknownPerson)
    | Error(people.LocalUser)
    | Error(people.Failed(..)) -> Denied
  }
}
