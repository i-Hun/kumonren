//// What the parts of the board of a team share: its ids, the refusals of a
//// call and the turns behind the attempts of the agent.

import audit
import gleam/bit_array
import gleam/crypto
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import rights
import sessions
import task_assignments
import tasks
import wisp

/// The assignee of a task that the agent does.
pub const agent = "agent"

/// One day, the longest lease of a task.
pub const lease_seconds = 86_400

/// The board of one team, and the store that names who changes it.
pub type Board {
  Board(context: Context, team: String, store: tasks.Store)
}

pub type Problem {
  Refused(tasks.Refusal)
  Turn(sessions.Refusal)
  Members(rights.Refusal)
  NotAssignee
  NoSandbox
}

pub fn new(context: Context, team: String, actor: audit.Actor) -> Board {
  Board(context:, team:, store: context.board_store(actor))
}

pub fn id(board: Board) -> String {
  "team/" <> board.team
}

pub fn refusable(result: Result(a, tasks.Refusal)) -> Result(a, Problem) {
  result.map_error(result, Refused)
}

pub fn get(board: Board, task_id: String) -> Result(tasks.Task, Problem) {
  tasks.get(board.store, board_id: id(board), task_id:) |> refusable
}

pub fn attempts(
  board: Board,
  task_id: String,
) -> Result(List(task_assignments.Attempted), Problem) {
  task_assignments.attempts(board.store, board_id: id(board), task_id:)
  |> refusable
}

pub fn digest(parts: List(String)) -> String {
  let text = string.join(parts, "\n")
  crypto.hash(crypto.Sha256, <<text:utf8>>)
  |> bit_array.base16_encode
  |> string.lowercase
}

/// Who holds an attempt.
pub type Worker {
  /// `origin` is the attempt whose conversation holds the work: a later claim
  /// of an expired attempt keeps it.
  Agent(person: String, origin: Int)
  Person(id: String)
}

pub fn worker(attempt: task_assignments.Attempted) -> Worker {
  let at = fn(person) { Agent(person:, origin: attempt.claim_no) }
  case string.split(attempt.worker_id, "/") {
    ["agent", person] -> at(person)
    ["agent", person, origin] ->
      int.parse(origin)
      |> result.map(Agent(person, _))
      |> result.lazy_unwrap(fn() { at(person) })
    ["person", person] -> Person(person)
    _ -> Person(attempt.worker_id)
  }
}

/// The last attempt that the agent made.
pub fn latest_run(
  attempts: List(task_assignments.Attempted),
) -> Option(#(String, Int)) {
  list.fold(attempts, None, fn(found, attempt) {
    case worker(attempt) {
      Agent(person:, origin:) -> Some(#(person, origin))
      Person(..) -> found
    }
  })
}

/// The name of the conversation of one attempt, at most 64 characters.
pub fn conversation_name(revision: Int, task_id: String) -> String {
  "task-"
  <> int.to_string(revision)
  <> "-"
  <> string.slice(digest([task_id]), at_index: 0, length: 32)
}

/// The newest turn of a conversation and its session. It asks no membership:
/// a run is settled and stopped also after its starter left the team.
pub fn turn(
  board: Board,
  person: String,
  origin: Int,
  task_id: String,
) -> Result(Option(#(String, sessions.Turn)), Problem) {
  let name = conversation_name(origin, task_id)
  case board.context.conversations.find_team(person, board.team, name) {
    Error(refusal) ->
      case refusal == rights.NotFound {
        True -> Ok(None)
        False -> Error(Members(refusal))
      }
    Ok(session_id) -> newest(board.context, session_id)
  }
}

fn newest(
  context: Context,
  session_id: String,
) -> Result(Option(#(String, sessions.Turn)), Problem) {
  case sessions.read_session(context.turns, session_id:) {
    Error(refusal) ->
      case refusal == sessions.UnknownSession {
        True -> Ok(None)
        False -> Error(Turn(refusal))
      }
    Ok(entries) ->
      list.fold(entries, None, fn(found, entry) {
        case entry.turn {
          Some(turn) -> Some(#(session_id, turn))
          None -> found
        }
      })
      |> Ok
  }
}

pub fn is_active(state: sessions.State) -> Bool {
  case state {
    sessions.Running | sessions.Waiting | sessions.Stopping -> True
    sessions.Stopped | sessions.Done(..) | sessions.Failed(..) -> False
  }
}

/// Whether the latest attempt of the agent still has a turn that works.
pub fn has_active_turn(
  board: Board,
  task_id: String,
  attempts: List(task_assignments.Attempted),
) -> Result(Bool, Problem) {
  case latest_run(attempts) {
    None -> Ok(False)
    Some(#(person, origin)) -> {
      use found <- result.map(turn(board, person, origin, task_id))
      case found {
        Some(#(_, turn)) -> is_active(turn.state)
        None -> False
      }
    }
  }
}

/// A turn that stops at once may let a waiting message open the next one.
const stops = 5

/// Asks every turn of the conversation to stop.
pub fn stop(
  board: Board,
  person: String,
  origin: Int,
  task_id: String,
) -> Result(Nil, Problem) {
  stop_newest(board, person, origin, task_id, stops)
}

fn stop_newest(
  board: Board,
  person: String,
  origin: Int,
  task_id: String,
  left: Int,
) -> Result(Nil, Problem) {
  use found <- result.try(turn(board, person, origin, task_id))
  let again = fn() { stop_newest(board, person, origin, task_id, left - 1) }
  case found {
    None -> Ok(Nil)
    Some(#(session_id, sessions.Turn(turn_id:, state:))) ->
      case state {
        sessions.Running | sessions.Waiting if left > 0 ->
          case sessions.stop_turn(board.context.turns, session_id:, turn_id:) {
            Ok(sessions.StopAsked) -> Ok(Nil)
            Ok(sessions.StoppedNow) -> again()
            Error(refusal) ->
              case refusal == sessions.TurnFinished {
                True -> again()
                False -> Error(Turn(refusal))
              }
          }
        sessions.Running | sessions.Waiting -> {
          wisp.log_warning("task turns not stopped: " <> task_id)
          Ok(Nil)
        }
        sessions.Stopping
        | sessions.Stopped
        | sessions.Done(..)
        | sessions.Failed(..) -> Ok(Nil)
      }
  }
}
