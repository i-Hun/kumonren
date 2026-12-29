//// The priority of a card as a request names it, and its change.

import audit
import gleam/dynamic/decode
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/team_board/shared.{type Board, type Problem}
import task_comments
import task_priority.{type Priority}
import tasks

const unknown = tasks.Invalid("priority")

/// A card that names none is normal. An unknown word is refused.
pub fn or_normal(word: Option(String)) -> Result(Priority, tasks.Refusal) {
  case word {
    None -> Ok(task_priority.normal)
    Some(word) -> named(Some(word))
  }
}

pub fn named(word: Option(String)) -> Result(Priority, tasks.Refusal) {
  option.to_result(word, unknown)
  |> result.try(fn(word) {
    task_priority.from_text(word) |> result.replace_error(unknown)
  })
}

/// The body of the action `priority`; every other action fails to decode.
pub fn action() -> decode.Decoder(Option(String)) {
  use action <- decode.field("action", decode.string)
  use word <- decode.optional_field(
    "priority",
    None,
    decode.optional(decode.string),
  )
  case action {
    "priority" -> decode.success(word)
    _ -> decode.failure(None, "the priority action")
  }
}

pub fn change(
  board: Board,
  person: String,
  task_id: String,
  key: String,
  word: Option(String),
) -> Result(tasks.Outcome, Problem) {
  use priority <- result.try(named(word) |> shared.refusable)
  task_comments.prioritize(
    board.context.database,
    shared.id(board),
    task_id,
    audit.Person(person),
    shared.digest([shared.id(board), person, key]),
    priority,
  )
  |> shared.refusable
}
