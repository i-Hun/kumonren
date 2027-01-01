//// Board ids, refusals and the turns behind the attempts of the agent.

import audit
import gleam/bit_array
import gleam/crypto
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/autonomy
import hub/context.{type Context}
import hub/task_evidence
import rights
import sessions
import task_assignments
import task_goals
import tasks

pub const agent = "agent"

/// One day, the longest lease of a task.
pub const lease_seconds = 86_400

pub type Board {
  Board(
    context: Context,
    team: String,
    store: tasks.Store,
    owner: Option(String),
  )
}

pub type Problem {
  Refused(tasks.Refusal)
  Turn(sessions.Refusal)
  Members(rights.Refusal)
  NotAssignee
  NoSandbox
  ModelChanged
  /// The starter wrote into the conversation of an attempt before the board did.
  ConversationUsed
}

pub fn new(context: Context, team: String, actor: audit.Actor) -> Board {
  Board(context:, team:, store: context.board_store(actor), owner: None)
}

pub fn personal(context: Context, person: String, actor: audit.Actor) -> Board {
  Board(
    context:,
    team: "",
    store: context.board_store(actor),
    owner: Some(person),
  )
}

/// Nobody accepts what a person did, and with full autonomy nobody accepts what the
/// agent did either. The task keeps what held when it got its assignee.
pub fn acceptance(
  board: Board,
  assignee: Option(String),
) -> task_assignments.Acceptance {
  case
    assignee == Some(agent) && autonomy.needs_acceptance(board.context.autonomy)
  {
    True -> task_assignments.needs_review
    False -> task_assignments.no_review
  }
}

/// Legacy personal plan text never opts into a team review policy.
pub fn requires_evidence(board: Board, task: tasks.Task) -> Bool {
  { board.owner == None || task.agent_review }
  && task_evidence.required_for(task.body, task.agent_review)
}

pub fn team_of(board: Board) -> Option(String) {
  case board.owner {
    Some(_) -> None
    None -> Some(id(board))
  }
}

pub fn id(board: Board) -> String {
  case board.owner {
    Some(person) -> "person/" <> person
    None -> "team/" <> board.team
  }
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

pub type Worker {
  /// `origin` is the attempt whose conversation holds the work: a later claim
  /// of an expired attempt keeps it.
  Agent(person: String, origin: Int)
  Person(id: String)
}

pub fn worker(attempt: task_assignments.Attempted) -> Worker {
  worker_of(attempt.worker_id, attempt.claim_no)
}

pub fn worker_of(worker_id: String, claim_no: Int) -> Worker {
  let at = fn(person) { Agent(person:, origin: claim_no) }
  case string.split(worker_id, "/") {
    ["agent", person] -> at(person)
    ["agent", person, origin] ->
      int.parse(origin)
      |> result.map(Agent(person, _))
      |> result.lazy_unwrap(fn() { at(person) })
    ["person", person] -> Person(person)
    _ -> Person(worker_id)
  }
}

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

/// The board must have written the first message, even if the starter moved
/// another message ahead of it in the queue.
pub fn opening(entries: List(sessions.Entry)) -> Option(sessions.Entry) {
  list.find(entries, fn(entry) { entry.sequence == 1 }) |> option.from_result
}

pub fn goals(context: Context) -> task_goals.Store {
  task_goals.postgres(context.database)
}

pub fn cycle_turn(
  entries: List(sessions.Entry),
  cycle: task_goals.Cycle,
) -> Option(sessions.Turn) {
  list.find(entries, fn(entry) {
    Some(entry.sequence) == cycle.message_sequence
  })
  |> option.from_result
  |> option.then(fn(entry) { entry.turn })
}

pub fn is_goal(board: Board, task_id: String) -> Result(Bool, Problem) {
  task_goals.plan(goals(board.context), task_id)
  |> result.map(fn(plan) { option.is_some(plan.goal) })
  |> refusable
}

pub fn entries(
  context: Context,
  session_id: String,
) -> Result(List(sessions.Entry), Problem) {
  case sessions.read_session(context.turns, session_id:) {
    Ok(entries) -> Ok(entries)
    Error(refusal) ->
      case refusal == sessions.UnknownSession {
        True -> Ok([])
        False -> Error(Turn(refusal))
      }
  }
}

pub fn is_active(state: sessions.State) -> Bool {
  case state {
    sessions.Running | sessions.Waiting | sessions.Stopping -> True
    sessions.Stopped | sessions.Done(..) | sessions.Failed(..) -> False
  }
}

/// Whether a turn of the conversation works: the starter may be talking there.
pub fn talking(entries: List(sessions.Entry)) -> Bool {
  list.any(entries, fn(entry) {
    case entry.turn {
      Some(turn) -> is_active(turn.state)
      None -> False
    }
  })
}
