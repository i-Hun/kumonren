//// Checks of the values that a call brings, before they reach a table. Pure.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import tasks/domain.{
  type Assignment, type Attempt, type ClaimRequest, type Ending, type Link,
  type NewTask, type Refusal, BlockedBy, Cycle, Finished, Invalid, NewTask,
  Released,
}

/// One day.
const max_ttl_seconds = 86_400

const id_limit = 128

const result_limit = 100_000

const note_limit = 4000

const id_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.:/"

/// An identifier is 1..128 characters from `A-Za-z0-9-_.:/`.
pub fn check_identifier(value: String, field: String) -> Result(Nil, Refusal) {
  let characters = string.to_graphemes(value)
  let length = list.length(characters)
  let known = list.all(characters, string.contains(id_characters, _))
  case length > 0 && length <= id_limit && known {
    True -> Ok(Nil)
    False -> Error(Invalid(field:))
  }
}

/// PostgreSQL cannot store the zero character in a text.
fn check_text(value: String, field: String) -> Result(Nil, Refusal) {
  case string.contains(value, "\u{0000}") {
    True -> Error(Invalid(field:))
    False -> Ok(Nil)
  }
}

fn check_filled(value: String, field: String) -> Result(Nil, Refusal) {
  case value {
    "" -> Error(Invalid(field:))
    _ -> check_text(value, field)
  }
}

/// Checks the two ids. Whether the task exists is for the store to say.
pub fn check_task(board_id: String, task_id: String) -> Result(Nil, Refusal) {
  use _ <- result.try(check_identifier(board_id, "board_id"))
  check_identifier(task_id, "task_id")
}

/// The body may be empty. Parents are sorted, so that the same parents in
/// another order are the same task.
pub fn check_new_task(task: NewTask) -> Result(NewTask, Refusal) {
  use _ <- result.try(check_task(task.board_id, task.task_id))
  use _ <- result.try(check_filled(task.title, "title"))
  use _ <- result.try(check_assignee(task.assignee))
  use _ <- result.try(model(task.model))
  use _ <- result.try(model(task.chat_model))
  use _ <- result.try(check_text(task.body, "body"))
  use _ <- result.try(
    list.try_each(task.parents, check_identifier(_, "parents")),
  )
  use <- bool.guard(
    when: list.contains(task.parents, task.task_id),
    return: Error(Cycle),
  )
  let parents = task.parents |> list.unique |> list.sort(string.compare)
  Ok(NewTask(..task, parents:))
}

/// The operator's list lives in the hub; this check only guards storage.
pub fn model(name: Option(String)) -> Result(Nil, Refusal) {
  case name {
    None -> Ok(Nil)
    Some(value) -> check_filled(string.trim(value), "model")
  }
}

/// As at creation, a body may be empty. A title must say something.
pub fn edit(title: String, body: String) -> Result(Nil, Refusal) {
  use _ <- result.try(check_filled(string.trim(title), "title"))
  check_text(body, "body")
}

pub fn comment(text: String, limit: Int) -> Result(Nil, Refusal) {
  use <- bool.guard(string.trim(text) == "", Error(Invalid("text")))
  check_length(text, limit, "text")
}

/// A task cannot wait for itself. A longer cycle is found by the store.
pub fn check_link(link: Link) -> Result(Nil, Refusal) {
  use _ <- result.try(check_identifier(link.board_id, "board_id"))
  use _ <- result.try(check_identifier(link.parent_id, "parent_id"))
  use _ <- result.try(check_identifier(link.child_id, "child_id"))
  case link.parent_id == link.child_id {
    True -> Error(Cycle)
    False -> Ok(Nil)
  }
}

/// Checks the two ids. Any number passes: the store knows which attempts there
/// are.
pub fn check_attempt(attempt: Attempt) -> Result(Nil, Refusal) {
  check_task(attempt.board_id, attempt.task_id)
}

/// From one second to one day.
pub fn check_ttl(ttl_seconds: Int) -> Result(Nil, Refusal) {
  case ttl_seconds >= 1 && ttl_seconds <= max_ttl_seconds {
    True -> Ok(Nil)
    False -> Error(Invalid(field: "ttl_seconds"))
  }
}

/// Gives the first value that is not valid.
pub fn check_claim(request: ClaimRequest) -> Result(Nil, Refusal) {
  use _ <- result.try(check_task(request.board_id, request.task_id))
  use _ <- result.try(check_identifier(request.worker_id, "worker_id"))
  use _ <- result.try(check_identifier(request.claim_key, "claim_key"))
  use _ <- result.try(check_assignee(request.assignee))
  check_ttl(request.ttl_seconds)
}

/// A worker that blocks a task has to say why.
pub fn check_ending(ending: Ending) -> Result(Nil, Refusal) {
  case ending {
    BlockedBy(note:, ..) -> check_filled(note, "note")
    Finished | Released -> Ok(Nil)
  }
}

/// Nobody, or 1..128 characters.
pub fn check_assignee(assignee: Option(String)) -> Result(Nil, Refusal) {
  case assignee {
    None -> Ok(Nil)
    Some("") -> Error(Invalid("assignee"))
    Some(value) -> check_length(value, id_limit, "assignee")
  }
}

/// Gives the first value that is not valid.
pub fn check_assignment(assignment: Assignment) -> Result(Nil, Refusal) {
  use _ <- result.try(check_task(assignment.board_id, assignment.task_id))
  check_assignee(assignment.assignee)
}

/// Up to 100,000 characters, or none.
pub fn check_result(value: Option(String)) -> Result(Nil, Refusal) {
  case value {
    None -> Ok(Nil)
    Some(value) -> check_length(value, result_limit, "result")
  }
}

/// Up to 4000 characters, or none.
pub fn check_note(value: Option(String)) -> Result(Nil, Refusal) {
  case value {
    None -> Ok(Nil)
    Some(value) -> check_length(value, note_limit, "note")
  }
}

/// PostgreSQL counts code points.
fn check_length(
  value: String,
  limit: Int,
  field: String,
) -> Result(Nil, Refusal) {
  let length = value |> string.to_utf_codepoints |> list.length
  use <- bool.guard(when: length > limit, return: Error(Invalid(field)))
  check_text(value, field)
}
