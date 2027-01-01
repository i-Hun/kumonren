//// The start of a task. A task of the agent is a turn in the caller's own
//// conversation with the team; its budgets are those of any such turn. A
//// repeat finds the attempt and the message of the first call.

import audit
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/access_record
import hub/card_files
import hub/card_model
import hub/file_api
import hub/message_intake
import hub/task_delivery
import hub/task_evidence as evidence
import hub/team_board/attempt_turn
import hub/team_board/card_message
import hub/team_board/part_agent
import hub/team_board/quarantine
import hub/team_board/review_policy
import hub/team_board/shared.{type Board, type Problem}
import hub/turn_sandbox
import rights
import sessions
import storage
import task_assignments
import task_goals
import tasks

/// `seen` is the attempt that the caller saw. The answer says whether this was
/// a repeat.
pub fn run(
  board: Board,
  person_id: String,
  task: tasks.Task,
  seen: Int,
) -> Result(tasks.Outcome, Problem) {
  use outcome <- result.try(start(board, person_id, task, seen, None))
  // A time that a personal card waited for is over once it runs.
  case board.owner {
    Some(_) ->
      task_goals.unschedule(shared.goals(board.context), task.task_id, note: "")
      |> shared.refusable
      |> result.replace(outcome)
    None -> Ok(outcome)
  }
}

pub fn scheduled(
  board: Board,
  task: tasks.Task,
  due: task_goals.Due,
) -> Result(tasks.Outcome, Problem) {
  start(
    board,
    due.by,
    task,
    due.claim_no,
    Some(task_goals.Start(due.at, due.by)),
  )
}

fn start(
  board: Board,
  person_id: String,
  task: tasks.Task,
  seen: Int,
  expected: option.Option(task_goals.Start),
) -> Result(tasks.Outcome, Problem) {
  let by_agent = task.assignee == Some(shared.agent)
  use _ <- result.try(case board.owner {
    None ->
      evidence.check_review_for(task.body, task.acceptance, task.agent_review)
      |> shared.refusable
    Some(_) -> Ok(Nil)
  })
  use <- bool.guard(
    !by_agent && task.assignee != Some(person_id),
    Error(shared.NotAssignee),
  )
  use <- bool.guard(
    by_agent && access.sandbox(board.context) == None,
    Error(shared.NoSandbox),
  )
  let worker_id = case by_agent {
    True -> shared.agent <> "/" <> person_id
    False -> "person/" <> person_id
  }
  use attempts <- result.try(shared.attempts(board, task.task_id))
  // The attempt that the first call of this one made.
  let mine =
    list.any(attempts, fn(attempt) {
      attempt.claim_no == seen + 1 && attempt.worker_id == worker_id
    })
  case mine && task.claim_no == seen + 1 {
    True ->
      case by_agent && task.status == tasks.Running {
        True -> {
          use reason <- result.try(review_policy.running_limit(board, task))
          use <- bool.guard(
            reason != None,
            Error(shared.Refused(tasks.NotAllowed)),
          )
          open(board, person_id, task, seen + 1, attempts)
          |> result.replace(tasks.Repeated)
        }
        False -> Ok(tasks.Repeated)
      }
    False -> {
      use <- bool.guard(
        task.claim_no != seen,
        Error(shared.Refused(tasks.StaleClaim)),
      )
      use _ <- result.try(review_policy.may_start(board, task, attempts))
      use active <- result.try(attempt_turn.has_active_turn(
        board,
        task.task_id,
        attempts,
      ))
      use <- bool.guard(active, Error(shared.Refused(tasks.NotAllowed)))
      use #(lease, task) <- result.try(claim(
        board,
        task,
        seen,
        worker_id,
        person_id,
        expected,
      ))
      case by_agent {
        True ->
          open(board, person_id, task, lease.claim_no, attempts)
          |> result.replace(tasks.Applied)
        False -> Ok(tasks.Applied)
      }
    }
  }
}

fn claim(
  board: Board,
  task: tasks.Task,
  seen: Int,
  worker_id: String,
  person_id: String,
  expected: option.Option(task_goals.Start),
) -> Result(#(tasks.Lease, tasks.Task), Problem) {
  use tx <- storage.transaction(board.context.database, fn(error) {
    shared.Refused(task_delivery.failed(error))
  })
  let actor = case board.owner != None && task.assignee == Some(shared.agent) {
    True -> audit.Engine
    False -> audit.Person(person_id)
  }
  let store = tasks.postgres_recorded(tx, actor)
  use lease <- result.try(
    tasks.claim(
      store,
      board_id: shared.id(board),
      task_id: task.task_id,
      worker_id:,
      claim_key: "start-" <> shared.digest([task.task_id, int.to_string(seen)]),
      ttl_seconds: shared.lease_seconds,
      assignee: task.assignee,
    )
    |> result.map_error(fn(refusal) {
      // Somebody else started this attempt first.
      case refusal == tasks.ClaimKeyReused {
        True -> shared.Refused(tasks.StaleClaim)
        False -> shared.Refused(refusal)
      }
    }),
  )
  let stale = Error(shared.Refused(tasks.StaleClaim))
  use <- bool.guard(lease.claim_no != seen + 1, stale)
  // An edit may have won the card lock. Use its text, and never let an
  // invalidated schedule run the changed card on the old member's authority.
  use latest <- result.try(
    tasks.get(store, shared.id(board), task.task_id) |> shared.refusable,
  )
  // Check the choice frozen by this claim, not the earlier read. A refusal
  // rolls back the claim itself, so the member can still edit the card.
  use <- bool.guard(
    latest.assignee == Some(shared.agent) && latest.model != task.model,
    Error(shared.ModelChanged),
  )
  use _ <- result.try(case latest.assignee == Some(shared.agent) {
    True ->
      card_model.require(board.context, latest.model)
      |> result.map_error(shared.Turn)
      |> result.replace(Nil)
    False -> Ok(Nil)
  })
  use <- bool.guard(board.owner != None, Ok(#(lease, latest)))
  use plan <- result.try(
    task_goals.plan(task_goals.postgres(tx), task.task_id) |> shared.refusable,
  )
  use <- bool.guard(expected != None && plan.start != expected, stale)
  let review = latest.agent_review
  use _ <- result.try(
    evidence.check_review_for(latest.body, latest.acceptance, review)
    |> shared.refusable,
  )
  use _ <- result.try(
    evidence.check_criteria_for(latest.body, plan.goal != None, review)
    |> shared.refusable,
  )
  Ok(#(lease, latest))
}

/// Sends the message of the attempt and stops it at once when the task was
/// cancelled or taken meanwhile, so no order of the two leaves a live turn.
fn open(
  board: Board,
  person_id: String,
  task: tasks.Task,
  revision: Int,
  attempts: List(task_assignments.Attempted),
) -> Result(Nil, Problem) {
  let name = shared.conversation_name(revision, task.task_id)
  use session_id <- result.try(
    conversation(board, person_id, name)
    |> result.map_error(shared.Members),
  )
  use plan <- result.try(
    task_goals.plan(shared.goals(board.context), task.task_id)
    |> shared.refusable,
  )
  use text <- result.try(card_message.build(
    board,
    task,
    plan,
    revision,
    attempts,
  ))
  let cycle = task_goals.Key(task.task_id, claim_no: revision, cycle_no: 1)
  let refuse = fn() {
    case board.owner {
      Some(_) -> Error(shared.ConversationUsed)
      None -> abandon(board, person_id, task.task_id, revision)
    }
  }
  // Looked at first, so that nothing is sent into a conversation that is used.
  use before <- result.try(shared.entries(board.context, session_id))
  let used = case shared.opening(before) {
    Some(_) if board.owner != None -> True
    Some(first) ->
      first.correction == Some(sessions.Cancelled)
      || file_api.without_files(first.text) != file_api.without_files(text)
    None -> False
  }
  use <- bool.lazy_guard(used, refuse)
  use _ <- result.try(case shared.opening(before) {
    Some(_) -> Ok(Nil)
    None ->
      part_agent.keep(board, person_id, task.task_id, revision, session_id)
  })
  // A repeat sends the message of the first call, whatever files came since.
  use text <- result.try(case shared.opening(before) {
    Some(first) -> Ok(first.text)
    None ->
      card_files.for_run(board, task.task_id, person_id, session_id, text)
      |> result.try_recover(quarantine.without_files(
        board,
        task,
        revision,
        plan,
        _,
      ))
  })
  use sandbox <- result.try(turn_sandbox.for_card(board, task.task_id))
  // Before the message: the engine may claim its turn at once.
  use _ <- result.try(case plan.goal {
    Some(_) ->
      task_goals.open_cycle(shared.goals(board.context), cycle, session_id)
      |> shared.refusable
    None -> Ok(Nil)
  })
  let accepted =
    board.context.accept_with_choice(
      session_id,
      name,
      text,
      sandbox,
      message_intake.Task(
        message_intake.Board(task.task_id, revision, person_id),
        task.model,
        name,
        fn(tx, session, sequence) {
          task_delivery.opening(
            tx,
            shared.id(board),
            cycle,
            person_id,
            session,
            sequence,
          )
        },
      ),
    )
  use <- bool.lazy_guard(accepted == Error(sessions.OtherModel), refuse)
  use <- bool.lazy_guard(accepted == Error(sessions.AgentQuarantined), fn() {
    quarantine.quarantine(board, task, revision, plan)
  })
  use receipt <- result.try(result.map_error(accepted, shared.Turn))
  use _ <- result.try(case plan.goal {
    Some(_) ->
      task_goals.sent(
        shared.goals(board.context),
        cycle,
        receipt.sequence,
        replaces: None,
      )
      |> shared.refusable
    None -> Ok(Nil)
  })
  use after <- result.try(shared.entries(board.context, session_id))
  let overtaken = case shared.opening(after) {
    Some(first) ->
      first.correction == Some(sessions.Cancelled)
      || first.sequence != receipt.sequence
    None -> False
  }
  use <- bool.lazy_guard(overtaken, fn() {
    let refused = refuse()
    use _ <- result.try(stop_message(board, session_id, receipt.sequence))
    refused
  })
  use now <- result.try(shared.get(board, task.task_id))
  let ours = now.claim_no == revision
  case ours && now.status == tasks.Running {
    True -> Ok(Nil)
    False -> stop_message(board, session_id, receipt.sequence)
  }
}

/// An attempt whose opening was cancelled or overtaken has no result of its
/// own. The next start has another conversation.
fn abandon(
  board: Board,
  person_id: String,
  task_id: String,
  revision: Int,
) -> Result(Nil, Problem) {
  use _ <- result.try(
    tasks.release(board.store, shared.id(board), task_id, revision)
    |> shared.refusable,
  )
  let stopped =
    attempt_turn.stop_revision(board, person_id, revision, task_id, revision)
  use _ <- result.try(stopped)
  Error(shared.ConversationUsed)
}

/// Stops the turn that a message of this conversation opened, if it has one.
fn stop_message(
  board: Board,
  session_id: String,
  sequence: Int,
) -> Result(Nil, Problem) {
  use entries <- result.try(shared.entries(board.context, session_id))
  list.filter(entries, fn(entry) { entry.sequence == sequence })
  |> list.filter_map(fn(entry) { option.to_result(entry.turn, Nil) })
  |> list.try_each(attempt_turn.stop_turn(board.context, session_id, _))
}

/// The caller's conversation of this name with the agent, a new one if they
/// had none. The route has checked the membership.
pub fn conversation(
  board: Board,
  person_id: String,
  name: String,
) -> Result(String, rights.Refusal) {
  let context = board.context
  let found = case board.owner {
    Some(owner) if owner == person_id ->
      access.conversation(context, owner, name)
    Some(_) -> Error(rights.Denied)
    None -> {
      let new_id =
        crypto.strong_random_bytes(16)
        |> bit_array.base16_encode
        |> string.lowercase
      context.conversations.open_team(person_id, board.team, name, new_id)
    }
  }
  case found, access_record.conversation(context, person_id, found) {
    Ok(_), Error(_) -> Error(rights.TryAgain)
    Ok(session_id), Ok(Nil) -> Ok(session_id)
    Error(refusal), _ -> Error(refusal)
  }
}
