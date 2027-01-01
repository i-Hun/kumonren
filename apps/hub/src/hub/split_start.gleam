//// The initial dispatch and recovery use the same board claim and opening key.

import agent_fence
import audit
import delegation.{type Part, type Split}
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import hub/card_model
import hub/context.{type Context}
import hub/purpose
import hub/split_guard
import hub/split_rights
import hub/split_scope
import hub/team_board/shared.{type Board}
import hub/team_board/start
import pog
import registry
import sessions
import skill_hub
import storage
import task_assignments
import task_models
import task_personal
import task_priority
import tasks

pub type Failure {
  Unread
  /// The agent of the part is not there for the lead any more.
  AgentGone
  BoardProblem(shared.Problem)
  AgentTaken
  AgentProblem(registry.Refusal)
  FenceFailed(storage.Failure)
}

/// Freeze every authorized part with the split. A board pass can be the
/// first to create its card, after the settings have changed.
pub fn pin(
  tx: pog.Connection,
  board: String,
  lead: String,
  parts: List(Part),
) -> Result(Nil, shared.Problem) {
  use setting <- result.try(task_models.setting(tx, board) |> shared.refusable)
  use part <- list.try_each(parts)
  override(tx, board, part, setting, Some(lead)) |> result.replace(Nil)
}

/// Inheritance stays visible on the board. Only a purpose setting (or a
/// pin that no longer matches the board) needs a model on the new card.
fn override(
  db: pog.Connection,
  board: String,
  part: Part,
  setting: option.Option(String),
  lead: option.Option(String),
) -> Result(option.Option(String), shared.Problem) {
  let kind = case part.agent {
    "" -> "subagent"
    _ -> "specialist"
  }
  let inherited = case setting, lead {
    Some(name), _ -> Some(#(name, "card"))
    None, Some(name) -> Some(#(name, "lead"))
    None, None -> None
  }
  case inherited {
    None -> Ok(None)
    Some(#(name, source)) -> {
      use choice <- result.map(
        purpose.pin(db, board, kind, part.task_id, name, source)
        |> result.map_error(shared.Turn),
      )
      case choice.model == name && choice.source == source {
        True -> None
        False -> Some(choice.model)
      }
    }
  }
}

/// Called only for a missing first turn. A cancelled or superseded attempt
/// must never become a new one.
pub fn begin(
  context: Context,
  split: Split,
  part: Part,
  count: Int,
) -> Result(Nil, Failure) {
  use _ <- result.try(
    split_rights.resume(context, split, part)
    |> result.map_error(fn(stop) {
      case stop {
        split_rights.Refused(_) -> AgentGone
        split_rights.Unknown -> Unread
      }
    }),
  )
  let board = board(context, split.person, split.team)
  use task <- result.try(
    task(board, split, part, count) |> result.map_error(BoardProblem),
  )
  use <- bool.guard(!unopened(task), Ok(Nil))
  use _ <- result.try(choose_agent(context, split, part))
  let started = start.run(board, split.person, task, 0)
  // Keep a blocked executor from preventing its siblings from starting.
  use <- bool.guard(
    started == Error(shared.Turn(sessions.AgentQuarantined)),
    Ok(Nil),
  )
  started |> result.replace(Nil) |> result.map_error(BoardProblem)
}

/// `begin` for the board pass. The lead of a background call is not told why a
/// part did not start: one that never can is blocked, and so has ended.
pub fn recover(
  context: Context,
  split: Split,
  part: Part,
  count: Int,
) -> Result(Nil, Failure) {
  let begun = begin(context, split, part, count)
  let gone = begun == Error(AgentGone)
  let model_gone =
    begun == Error(BoardProblem(shared.Turn(sessions.ModelUnavailable)))
  use <- bool.guard(!split.background || { !gone && !model_gone }, begun)
  let board = board(context, split.person, split.team)
  let id = part.task_id
  let blocked = {
    use task <- result.try(task(board, split, part, count))
    use <- bool.guard(!unopened(task), Ok(Nil))
    use _ <- result.try(
      case task.claim_no {
        0 ->
          tasks.claim(
            board.store,
            board_id: shared.id(board),
            task_id: id,
            worker_id: shared.agent <> "/" <> split.person,
            claim_key: "never-" <> id,
            ttl_seconds: shared.lease_seconds,
            assignee: Some(shared.agent),
          )
          |> result.replace(Nil)
        _ -> Ok(Nil)
      }
      |> shared.refusable,
    )
    let #(note, notice) = case gone {
      True -> card_model.agent_gone()
      False -> #(
        card_model.note(task.model),
        Some(card_model.notice(task.model)),
      )
    }
    // Refused if another hub has sent the message meanwhile.
    task_personal.failed(
      context.database,
      shared.id(board),
      id,
      1,
      task_personal.CannotStart,
      note,
      notice,
    )
    |> shared.refusable
  }
  result.map_error(blocked, BoardProblem)
}

/// Neither started nor settled. The claim may be there without its message.
fn unopened(task: tasks.Task) -> Bool {
  { task.claim_no == 0 && task.status != tasks.Cancelled }
  || { task.claim_no == 1 && task.status == tasks.Running }
}

/// Where the cards of a split of this person and team are.
pub fn board(context: Context, person: String, team: String) -> Board {
  case split_scope.team_scope(team) {
    Some(_) -> shared.new(context, team, audit.Engine)
    None -> shared.personal(context, person, audit.Engine)
  }
}

fn task(
  board: Board,
  split: Split,
  part: Part,
  count: Int,
) -> Result(tasks.Task, shared.Problem) {
  case shared.get(board, part.task_id) {
    Ok(task) -> Ok(task)
    Error(problem) -> {
      use <- bool.guard(
        problem != shared.Refused(tasks.UnknownTask),
        Error(problem),
      )
      use chat_model <- result.try(
        split_guard.lead_model(board.context, split)
        |> result.map_error(shared.Turn),
      )
      let db = board.context.database
      use setting <- result.try(
        task_models.setting(db, shared.id(board)) |> shared.refusable,
      )
      use model <- result.try(override(
        db,
        shared.id(board),
        part,
        setting,
        chat_model,
      ))
      let body =
        "This is part "
        <> int.to_string(part.position + 1)
        <> " of "
        <> int.to_string(count)
        <> " of work that another turn of the agent split (turn "
        <> split.lead_turn_id
        <> "). Your answer goes back to it: answer with the result of this part only.\n\n"
        <> part.instructions
      use _ <- result.try(
        tasks.create_card(
          board.store,
          board_id: shared.id(board),
          task_id: part.task_id,
          title: part.title,
          body:,
          acceptance: task_assignments.no_review,
          parents: [],
          assignee: Some(shared.agent),
          model:,
          chat_model:,
          priority: task_priority.normal,
        )
        |> shared.refusable,
      )
      shared.get(board, part.task_id)
    }
  }
}

fn choose_agent(
  context: Context,
  split: Split,
  part: Part,
) -> Result(Nil, Failure) {
  case split_rights.address(part.agent, split.lead_agent) {
    None -> Ok(Nil)
    Some(#(scope, name)) ->
      case
        skill_hub.choose_agent(
          context.database,
          conversation: part.session_id,
          scope:,
          name:,
        )
      {
        Ok(True) -> {
          let migrated =
            list.any(split.parts, fn(stored) {
              stored.task_id == part.task_id && stored.instructions == ""
            })
          use <- bool.guard(!migrated, Ok(Nil))
          // Migrated parts predate every decision. Read history after choosing
          // so later quarantines can find the executor through its choice.
          use decision <- result.try(
            agent_fence.latest(context.database, scope, name)
            |> result.map_error(FenceFailed),
          )
          use <- bool.guard(decision.revision == 0, Ok(Nil))
          task_assignments.stop_attempts(context.database, [
            #(part.task_id, 1, split.person),
          ])
          |> result.map_error(FenceFailed)
        }
        Ok(False) -> Error(AgentTaken)
        Error(refusal) -> Error(AgentProblem(refusal))
      }
  }
}
