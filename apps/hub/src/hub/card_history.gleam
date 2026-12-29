//// The history of a card as its page shows it, and the entries of the schedule
//// and the files that no change of the board records.

import audit
import gleam/dict
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/record
import hub/team_board/shared.{type Board, type Problem}
import task_assignments
import task_history

pub fn read(
  board: Board,
  task_id: String,
  attempts: List(task_assignments.Attempted),
) -> Result(Json, Problem) {
  let agent =
    list.filter_map(attempts, fn(attempt) {
      let by_agent = case shared.worker(attempt) {
        shared.Agent(..) -> True
        shared.Person(id:) -> string.starts_with(id, "session/")
      }
      case by_agent {
        True -> Ok(attempt.claim_no)
        False -> Error(Nil)
      }
    })
  use found <- result.map(
    task_history.read(board.context.database, shared.id(board), task_id, agent)
    |> shared.refusable,
  )
  json.array(found, fn(entry) {
    json.object([
      #("change", json.string(entry.change)),
      #("who", json.string(entry.who)),
      #("at", json.int(entry.at)),
      #("detail", json.nullable(entry.detail, json.string)),
    ])
  })
}

pub fn scheduled(board: Board, task_id: String, person: String) -> Nil {
  keep(board, task_id, audit.Person(person), None, "task.schedule")
}

/// The hub starts it, as the member who scheduled it.
pub fn started_on_time(board: Board, task_id: String, person: String) -> Nil {
  keep(board, task_id, audit.Engine, Some(person), "task.scheduled_start")
}

/// The entry does not name the file.
pub fn file_removed(board: Board, task_id: String, person: String) -> Nil {
  keep(board, task_id, audit.Person(person), None, "file.removed")
}

fn keep(
  board: Board,
  task_id: String,
  actor: audit.Actor,
  on_behalf_of: Option(String),
  name: String,
) -> Nil {
  let target = task_history.target(task_id)
  let entry = record.action(actor, on_behalf_of, name, target, audit.Done)
  let facts = dict.from_list([#("board", audit.Code(shared.id(board)))])
  record.keep(board.context, audit.Action(..entry, facts:))
}
