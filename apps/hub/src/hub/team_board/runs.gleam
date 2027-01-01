//// The turn of an attempt of a card: which one it is, whether it works and how
//// to stop it.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/context.{type Context}
import hub/team_board/part_run
import hub/team_board/shared.{type Board, type Problem}
import rights
import sessions
import task_assignments
import task_goals
import task_personal

/// The turn of an attempt and its session: the original opening, an explicit
/// executor continuation or the current cycle of a goal.
/// The starter may write more there, and that is not
/// the work of the task. It asks no membership: a run is settled and
/// stopped also after its starter left the team.
pub fn turn(
  board: Board,
  person: String,
  origin: Int,
  task_id: String,
) -> Result(Option(#(String, sessions.Turn)), Problem) {
  use found <- result.map(turn_with_cycles(board, person, origin, task_id))
  option.map(found, fn(work) { #(work.0, work.1) })
}

/// Review needs the same origin's earlier worker turns as well as the last one.
/// A recovered lease keeps the original conversation and cycle keys.
pub fn turn_with_cycles(
  board: Board,
  person: String,
  origin: Int,
  task_id: String,
) -> Result(Option(#(String, sessions.Turn, List(task_goals.Cycle))), Problem) {
  case board.owner {
    Some(owner) if owner != person -> Ok(None)
    Some(_) -> personal_turn(board, origin, task_id)
    None -> team_turn(board, person, origin, task_id)
  }
}

fn personal_turn(
  board: Board,
  origin: Int,
  task_id: String,
) -> Result(Option(#(String, sessions.Turn, List(task_goals.Cycle))), Problem) {
  let found = part_run.resumed(board.context, task_id, origin, shared.Turn)
  use resumed <- result.try(found)
  case resumed {
    Some(#(session, id)) ->
      part_run.work(board.context, session, id, shared.Turn)
    None -> {
      use bound <- result.try(
        task_personal.opening(
          board.context.database,
          shared.id(board),
          task_id,
          origin,
        )
        |> shared.refusable,
      )
      case bound {
        task_personal.Bound(session, turn) -> {
          // Entries distinguish held questions and approvals from running
          // work. A later private follow-up is never a card cycle.
          use cycles <- result.try(
            task_goals.cycles(shared.goals(board.context), task_id)
            |> shared.refusable,
          )
          use messages <- result.map(shared.entries(board.context, session))
          let cycles =
            list.filter(cycles, fn(cycle) { cycle.key.claim_no == origin })
          case list.last(cycles) {
            Ok(cycle) if cycle.key.cycle_no > 1 ->
              shared.cycle_turn(messages, cycle)
              |> option.map(fn(found) { #(session, found, cycles) })
            Ok(_) | Error(Nil) ->
              case
                shared.opening(messages)
                |> option.then(fn(first) { first.turn })
              {
                Some(found) if found.turn_id == turn ->
                  Some(#(session, found, cycles))
                Some(_) | None -> None
              }
          }
        }
        task_personal.Unsent | task_personal.Erased -> Ok(None)
      }
    }
  }
}

fn team_turn(
  board: Board,
  person: String,
  origin: Int,
  task_id: String,
) -> Result(Option(#(String, sessions.Turn, List(task_goals.Cycle))), Problem) {
  let name = shared.conversation_name(origin, task_id)
  case board.context.conversations.find_team(person, board.team, name) {
    Error(refusal) ->
      case refusal == rights.NotFound {
        True -> Ok(None)
        False -> Error(shared.Members(refusal))
      }
    Ok(session_id) -> {
      use resumed <- result.try(part_run.attempt(
        board.context,
        session_id,
        shared.Turn,
      ))
      case resumed {
        Some(id) -> part_run.work(board.context, session_id, id, shared.Turn)
        None -> {
          use cycles <- result.try(
            task_goals.cycles(shared.goals(board.context), task_id)
            |> shared.refusable,
          )
          use entries <- result.map(shared.entries(board.context, session_id))
          let cycles =
            list.filter(cycles, fn(cycle) { cycle.key.claim_no == origin })
          case list.last(cycles) {
            Ok(cycle) if cycle.key.cycle_no > 1 ->
              shared.cycle_turn(entries, cycle)
            Ok(_) | Error(Nil) ->
              shared.opening(entries) |> option.then(fn(first) { first.turn })
          }
          |> option.map(fn(turn) { #(session_id, turn, cycles) })
        }
      }
    }
  }
}

pub fn has_active_turn(
  board: Board,
  task_id: String,
  attempts: List(task_assignments.Attempted),
) -> Result(Bool, Problem) {
  case shared.latest_run(attempts) {
    None -> Ok(False)
    Some(#(person, origin)) -> {
      use found <- result.map(turn(board, person, origin, task_id))
      case found {
        Some(#(_, turn)) -> shared.is_active(turn.state)
        None -> False
      }
    }
  }
}

/// Asks the turn of the attempt to stop. What the starter wrote later is a
/// conversation of their own and goes on.
pub fn stop(
  board: Board,
  person: String,
  origin: Int,
  task_id: String,
) -> Result(Nil, Problem) {
  use found <- result.try(turn(board, person, origin, task_id))
  case found {
    None -> Ok(Nil)
    Some(#(session_id, turn)) -> stop_turn(board.context, session_id, turn)
  }
}

/// A delayed action on a claim must not stop a newer turn of the same
/// conversation. Resolve the turn first, then check its card revision.
pub fn stop_revision(
  board: Board,
  person: String,
  origin: Int,
  task_id: String,
  revision: Int,
) -> Result(Nil, Problem) {
  use found <- result.try(turn(board, person, origin, task_id))
  case found {
    None -> Ok(Nil)
    Some(#(session_id, turn)) -> {
      use now <- result.try(shared.get(board, task_id))
      case now.claim_no == revision {
        True -> stop_turn(board.context, session_id, turn)
        False -> Ok(Nil)
      }
    }
  }
}

pub fn stop_turn(
  context: Context,
  session_id: String,
  turn: sessions.Turn,
) -> Result(Nil, Problem) {
  case turn.state {
    sessions.Running | sessions.Waiting ->
      case
        sessions.stop_turn(context.turns, session_id:, turn_id: turn.turn_id)
      {
        Ok(_) -> Ok(Nil)
        Error(refusal) ->
          case refusal == sessions.TurnFinished {
            True -> Ok(Nil)
            False -> Error(shared.Turn(refusal))
          }
      }
    sessions.Stopping
    | sessions.Stopped
    | sessions.Done(..)
    | sessions.Failed(..) -> Ok(Nil)
  }
}

/// The conversation of an attempt, also while the turn of its next cycle is not
/// there yet.
pub fn conversation(
  board: Board,
  person: String,
  origin: Int,
  task_id: String,
) -> Result(Option(String), Problem) {
  case board.owner {
    Some(_) ->
      task_personal.opening(
        board.context.database,
        shared.id(board),
        task_id,
        origin,
      )
      |> shared.refusable
      |> result.map(fn(found) {
        case found {
          task_personal.Bound(session, _) -> Some(session)
          task_personal.Unsent | task_personal.Erased -> None
        }
      })
    None -> {
      let name = shared.conversation_name(origin, task_id)
      case board.context.conversations.find_team(person, board.team, name) {
        Ok(session_id) -> Ok(Some(session_id))
        Error(_) -> Ok(None)
      }
    }
  }
}
