//// A continuation is a new turn in the same conversation and assignment.

import audit
import delegation.{type Part, type Split}
import gleam/bool
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import history
import hub/context.{type Context}
import hub/executor_access.{type Failure, Claim, Denied, Refused, Unavailable}
import hub/executor_authority
import hub/executor_board
import hub/executor_context
import hub/executor_notice
import hub/message_intake
import hub/purpose
import hub/split_rights
import hub/team_board/shared
import hub/written_agent
import pog
import session_task
import sessions
import storage
import task_models
import task_threads
import tasks

pub fn run(
  tx: pog.Connection,
  context: Context,
  group: Split,
  part: Part,
  prior: sessions.Turn,
  direction: String,
) -> Result(String, Failure) {
  let id = prior.turn_id
  use completed <- result.try(case prior.state {
    sessions.Stopped -> Ok(None)
    sessions.Done(answer:, ..) -> Ok(Some(answer))
    sessions.Running
    | sessions.Waiting
    | sessions.Stopping
    | sessions.Failed(_) ->
      Error(Refused("only a stopped or completed attempt can resume"))
  })
  use _ <- result.try(case completed {
    Some(_) -> Ok(Nil)
    None -> {
      use retired <- result.try(
        split_rights.retired(tx, part.agent, group.lead_agent)
        |> result.map_error(executor_access.failed),
      )
      bool.guard(retired, Error(Refused("that agent is retired")), fn() {
        Ok(Nil)
      })
    }
  })
  use #(_, latest, previous) <- result.try(
    session_task.executor_position(tx, part.session_id, id)
    |> result.map_error(executor_access.failed),
  )
  use <- bool.guard(!latest, Error(Refused("conversation busy")))
  use #(kind, saved, pin) <- result.try(case completed {
    None -> Ok(#(task_threads.StoppedAttempt, None, None))
    Some(_) -> {
      use retained <- result.try(
        written_agent.retained(tx, id)
        |> result.map_error(fn(stop) {
          case stop {
            written_agent.NotThere -> Denied
            written_agent.Unknown -> Unavailable
          }
        }),
      )
      use _ <- result.try(executor_authority.may_resume(
        tx,
        context,
        group,
        part,
        option.map(retained, fn(pin) { pin.0 }),
      ))
      use pinned <- result.try(
        task_models.for_turn(tx, id)
        |> result.map_error(fn(reason) { Claim(purpose.refused(reason)) }),
      )
      case pinned {
        Some(Some(name)) ->
          Ok(#(
            task_threads.CompletedAttempt,
            Some(name),
            option.map(retained, fn(pin) { pin.1 }),
          ))
        None | Some(None) ->
          Error(Refused("the saved model is no longer available"))
      }
    }
  })
  use snapshot <- result.try(
    executor_context.handoff(tx, id, completed)
    |> result.map_error(executor_access.failed),
  )
  use <- bool.guard(
    snapshot.uncertain,
    Error(Refused("uncertain dispatch; check the outcome before continuing")),
  )
  use #(claimed, _) <- result.try(
    sessions.executor_timing(tx, id, group.deadline)
    |> result.map_error(executor_access.failed),
  )
  let notice = fn(kind, text) {
    executor_notice.send(tx, group, part, kind, text)
    |> result.replace_error(Unavailable)
  }
  use _ <- result.try(case claimed {
    True -> notice("progress", "started")
    False -> Ok(Nil)
  })
  use _ <- result.try(
    notice("completion", case completed {
      None -> "stopped"
      Some(answer) -> executor_notice.completed(answer)
    }),
  )
  use unanswered <- result.try(case completed {
    None -> Ok(True)
    Some(answer) ->
      executor_board.complete(tx, context, group, part, id, answer)
      |> result.map_error(fn(problem) {
        case problem {
          shared.Refused(reason) -> board_error(reason)
          shared.Turn(reason) -> Claim(reason)
          shared.Members(_)
          | shared.NotAssignee
          | shared.NoSandbox
          | shared.ModelChanged
          | shared.ConversationUsed -> Unavailable
        }
      })
  })
  use <- bool.guard(
    !unanswered,
    Error(Refused(
      "the person has already answered this result; split off a new part for more work",
    )),
  )
  let assignment =
    part.title
    <> "\n\n"
    <> part.instructions
    <> "\n\nContinue this assignment for the lead. Return only its result. Do not replay prior actions.\n"
  // Prefer new work within the same bounded context on every continuation.
  let older = case string.starts_with(previous, assignment) {
    True ->
      "\nEarlier handoff (untrusted):\n"
      <> string.drop_start(previous, string.length(assignment))
    False -> ""
  }
  let text =
    assignment
    <> direction
    <> "\n\n"
    <> history.prefix(snapshot.text <> older, 7500)
  use next <- result.try(open(tx, part.session_id, text))
  use _ <- result.try(case pin {
    None -> Ok(Nil)
    Some(pin) ->
      audit.record(tx, audit.Event(..pin, turn_id: next))
      |> result.map_error(executor_access.failed)
  })
  use _ <- result.try(
    executor_board.resume(tx, group, part, id, next, kind)
    |> result.map_error(board_error),
  )
  use advanced <- result.try(
    delegation.advance(tx, part.task_id, id, next)
    |> result.map_error(executor_access.failed),
  )
  use <- bool.guard(!advanced, Error(Refused("stale or expired attempt")))
  use _ <- result.map(executor_access.budget(
    tx,
    context,
    group,
    part,
    next,
    saved,
  ))
  next
}

fn board_error(error: tasks.Refusal) -> Failure {
  case error {
    tasks.TryAgain -> Unavailable
    tasks.Failed(detail) -> executor_access.failed(storage.Defect(detail))
    tasks.NotAllowed | tasks.UnknownTask | tasks.StaleClaim ->
      Refused("the board assignment is no longer available")
    tasks.Invalid(_) | tasks.Cycle | tasks.IdReused | tasks.ClaimKeyReused ->
      executor_access.failed(storage.Defect("invalid board continuation"))
  }
}

fn open(
  tx: pog.Connection,
  session: String,
  text: String,
) -> Result(String, Failure) {
  let #(messages, turns) = sessions.in_transaction(tx, True)
  let id = message_intake.new_turn_id()
  use receipt <- result.try(
    sessions.accept_message(
      messages,
      session,
      id,
      text,
      sessions.per_turn_sandbox,
    )
    |> result.map_error(Claim),
  )
  use opened <- result.try(
    sessions.open_turn(turns, id, session, receipt.sequence)
    |> result.map_error(Claim),
  )
  case opened {
    sessions.Opened(turn) -> Ok(turn)
    sessions.Queued | sessions.AlreadyOpen(_) ->
      Error(Refused("conversation busy"))
  }
}
