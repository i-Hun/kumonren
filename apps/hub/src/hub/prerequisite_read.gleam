//// The results of the cards that a personal card waited for, page by page. It
//// only reads, and only what the card of this turn depends on.

import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/held_call.{type Call}
import hub/send_reply
import hub/task_answer
import task_assignments
import task_threads
import tasks
import wisp.{type Response}

pub const tool = "read_prerequisite"

const listed = 20

/// Characters of one page of a result.
const page = 8000

/// Offered to a turn that runs a personal card with prerequisites.
pub fn of_claim(
  context: Context,
  turn_id: String,
  tools: List(String),
  next: fn(List(String)) -> Response,
) -> Response {
  case context.reports {
    [_, ..] -> next(tools)
    [] ->
      case cards(context, turn_id, None) {
        Ok([]) -> next(tools)
        Ok([_, ..]) -> next([tool, ..tools])
        Error(reason) -> task_answer.refused(reason)
      }
  }
}

/// The prerequisites of the personal cards that the turn runs now. With
/// `person`, only of cards that this person runs.
fn cards(
  context: Context,
  turn_id: String,
  person: Option(String),
) -> Result(List(#(String, String)), tasks.Refusal) {
  use runs <- result.try(task_threads.active(context.database, turn_id))
  let mine =
    list.filter(runs, fn(run) {
      case person {
        Some(person) -> run.board == "person/" <> person
        None -> string.starts_with(run.board, "person/")
      }
    })
  use found <- result.map(
    list.try_map(mine, fn(run) {
      use card <- result.map(tasks.get(
        tasks.postgres(context.database),
        run.board,
        run.task,
      ))
      case card.claim_no == run.claim_no {
        True -> list.map(card.parents, fn(parent) { #(run.board, parent) })
        False -> []
      }
    }),
  )
  list.unique(list.flatten(found))
}

fn arguments() -> decode.Decoder(#(Option(String), Int)) {
  use task <- decode.optional_field(
    "task",
    None,
    decode.optional(decode.string),
  )
  use offset <- decode.optional_field("offset", 0, decode.int)
  decode.success(#(task, offset))
}

pub fn run(context: Context, call: Call, person: String) -> Response {
  case json.parse(call.arguments, arguments()) {
    Ok(#(task, offset)) if offset >= 0 ->
      case answer(context, call, person, task, offset) {
        Ok(text) -> send_reply.done(text)
        Error(reason) -> refused(reason)
      }
    Ok(_) | Error(_) ->
      send_reply.done("Not read: give an optional task id and offset.")
  }
}

fn refused(reason: tasks.Refusal) -> Response {
  case reason == tasks.UnknownTask {
    True ->
      send_reply.done(
        "Not read: not a prerequisite of the card that this turn runs.",
      )
    False -> task_answer.refused(reason)
  }
}

fn answer(
  context: Context,
  call: Call,
  person: String,
  task: Option(String),
  offset: Int,
) -> Result(String, tasks.Refusal) {
  use found <- result.try(cards(context, call.grant.turn_id, Some(person)))
  case task {
    None -> index(context, found, offset)
    Some(id) -> {
      use card <- result.try(
        list.find(found, fn(card) { card.1 == id })
        |> result.replace_error(tasks.UnknownTask),
      )
      use text <- result.map(outcome(context, card))
      let all = string.to_utf_codepoints(text)
      let size = list.length(all)
      let shown =
        all
        |> list.drop(offset)
        |> list.take(page)
        |> string.from_utf_codepoints
      "Result of "
      <> id
      <> ", "
      <> int.to_string(size)
      <> " characters, from offset "
      <> int.to_string(offset)
      <> more(offset + page, size)
      <> "\n\n"
      <> shown
    }
  }
}

fn index(
  context: Context,
  found: List(#(String, String)),
  offset: Int,
) -> Result(String, tasks.Refusal) {
  let size = list.length(found)
  use lines <- result.map(
    found
    |> list.drop(offset)
    |> list.take(listed)
    |> list.try_map(fn(card) {
      use task <- result.try(tasks.get(
        tasks.postgres(context.database),
        card.0,
        card.1,
      ))
      use text <- result.map(outcome(context, card))
      "\n"
      <> card.1
      <> " "
      <> task.title
      <> " ("
      <> int.to_string(list.length(string.to_utf_codepoints(text)))
      <> " characters)"
    }),
  )
  int.to_string(size)
  <> " prerequisites"
  <> more(offset + listed, size)
  <> string.concat(lines)
}

fn more(next: Int, size: Int) -> String {
  case next < size {
    True -> ". Next offset: " <> int.to_string(next)
    False -> "."
  }
}

/// The newest result of a card, empty if it has none.
fn outcome(
  context: Context,
  card: #(String, String),
) -> Result(String, tasks.Refusal) {
  use attempts <- result.map(task_assignments.attempts(
    tasks.postgres(context.database),
    card.0,
    card.1,
  ))
  list.fold(attempts, None, fn(found, attempt) {
    option.or(attempt.result, found)
  })
  |> option.unwrap("")
}
