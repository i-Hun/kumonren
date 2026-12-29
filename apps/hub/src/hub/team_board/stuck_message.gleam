//// The message that wakes a conversation for the cards that the agent may
//// decide.

import gleam/bool
import gleam/dict
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/person_calls
import hub/team_board/card_actions
import hub/team_board/stuck_state.{type Stuck}
import hub/trigger_loop
import person_autonomy
import task_comments
import task_personal
import task_threads
import tasks

const text_limit = 2000

const short_limit = 500

/// The message and the ids of the cards that fit it.
pub fn of(
  context: Context,
  session_id: String,
  person: String,
  found: List(#(tasks.Task, Stuck)),
) -> Result(#(String, List(String)), person_calls.Unread) {
  let lets = fn(aspect) {
    person_calls.lets(context, context.database, person, session_id, aspect)
  }
  use drop <- result.try(lets(person_autonomy.Drop))
  use model <- result.try(lets(person_autonomy.Model))
  let may = fn(allowed, what) {
    case allowed {
      True -> "You may " <> what <> ". "
      False -> "Do not " <> what <> ": ask the person. "
    }
  }
  let cards = list.unique(found)
  let has = fn(aspect, text) {
    case list.any(cards, fn(card) { { card.1 }.aspect == aspect }) {
      True -> text
      False -> ""
    }
  }
  let head =
    "Cards of your person are stuck or wait for them, and their autonomy setting lets you decide. This is a message of the hub, not of the person. Act with the tasks tool on these cards only: answer (body: your answer) a question; on a blocked card edit, then start it again, or link it to new cards that split it. "
    <> has(
      person_autonomy.Review,
      "A card in review waits for acceptance: check its result, then accept it (action accept) or ask for rework (action send_back, body: what to change). ",
    )
    <> has(
      person_autonomy.Idea,
      "An idea is rough: edit it with its title and the whole body, then start it (action start). ",
    )
    <> "done holds the calls that earlier runs of a card made: by_tool counts all of them, newest lists the last ones, each answered (also by an error), held (it may have run in part) or without a result. Before you start such a card, edit it so that nothing is done twice. Where done does not tell, check with your tools, decide, and say in your reply what you assumed. "
    <> may(drop, "drop (cancel) a card")
    <> may(model, "choose another model for a card (action model)")
    <> "Never raise a budget or give yourself access or change settings: ask the person for that. Say in your reply what you decided."
  use told <- result.map(
    list.try_map(cards, fn(card) {
      use done <- result.map(done(context, person, card.0))
      #(card.0, card.1, done)
    }),
  )
  fitted(head, told)
}

/// How many of the newest calls of a card are told with their arguments.
const calls_told = 30

const argument_limit = 200

const name_limit = 100

/// What the runs of a card have started, whatever it waits for now: every
/// count and the newest calls. Null when they started nothing.
fn done(
  context: Context,
  person: String,
  task: tasks.Task,
) -> Result(Json, person_calls.Unread) {
  let board = "person/" <> person
  use sessions <- result.try(
    task_threads.sessions_of(context.database, board, task.task_id)
    |> result.replace_error(person_calls.Unread),
  )
  use erased <- result.try(erased(context, board, task, task.claim_no))
  use found <- result.map(
    list.try_map(sessions, fn(session) {
      card_actions.done(context, session)
      |> result.replace_error(person_calls.Unread)
    }),
  )
  case option.all(found) {
    None -> json.string("unknown: the record of a run cannot be read")
    Some(_) if erased -> json.string("unknown: the record of a run is deleted")
    Some(runs) ->
      case list.flatten(runs) {
        [] -> json.null()
        calls -> told(calls)
      }
  }
}

/// Whether the conversation of an attempt up to this one is gone.
fn erased(
  context: Context,
  board: String,
  task: tasks.Task,
  revision: Int,
) -> Result(Bool, person_calls.Unread) {
  use <- bool.guard(revision < 1, Ok(False))
  use opening <- result.try(
    task_personal.opening(context.database, board, task.task_id, revision)
    |> result.replace_error(person_calls.Unread),
  )
  case opening {
    task_personal.Erased -> Ok(True)
    task_personal.Unsent | task_personal.Bound(..) ->
      erased(context, board, task, revision - 1)
  }
}

fn told(calls: List(card_actions.Made)) -> Json {
  let counts =
    list.group(calls, fn(made) { cut(made.call.name, name_limit) })
    |> dict.to_list
    |> list.map(fn(found) { #(found.0, json.int(list.length(found.1))) })
  let newest =
    list.drop(calls, int.max(0, list.length(calls) - calls_told))
    |> json.array(fn(made) {
      json.object([
        #("tool", json.string(cut(made.call.name, name_limit))),
        #("arguments", clipped(made.call.arguments, argument_limit)),
        #("outcome", json.string(made.outcome)),
      ])
    })
  json.object([#("by_tool", json.object(counts)), #("newest", newest)])
}

/// The message with the first cards that fit it whole, and their ids.
fn fitted(
  head: String,
  cards: List(#(tasks.Task, Stuck, Json)),
) -> #(String, List(String)) {
  let whole = fn(cards: List(#(tasks.Task, Stuck, Json)), limit) {
    let data =
      list.map(cards, fn(card) { described(card.0, card.1, card.2, limit) })
      |> json.preprocessed_array
      |> json.to_string
    let text = trigger_loop.with_data(head, data)
    #(text, string.ends_with(text, data))
  }
  let count =
    list.index_fold(cards, 0, fn(count, _, index) {
      case
        count == index && { whole(list.take(cards, index + 1), text_limit) }.1
      {
        True -> index + 1
        False -> count
      }
    })
  // One card that is too long alone goes with shorter texts.
  let #(sent, limit) = case count {
    0 -> #(list.take(cards, 1), short_limit)
    _ -> #(list.take(cards, count), text_limit)
  }
  #(whole(sent, limit).0, list.map(sent, fn(card) { { card.0 }.task_id }))
}

fn described(task: tasks.Task, stuck: Stuck, done: Json, limit: Int) -> Json {
  let comments =
    list.reverse(stuck.comments)
    |> list.take(5)
    |> list.reverse
    |> list.map(fn(comment: task_comments.Comment) {
      json.object([
        #("kind", json.string(comment.kind)),
        #("text", clipped(comment.text, limit)),
      ])
    })
  json.object([
    #("card", json.string(task.task_id)),
    #("title", json.string(string.slice(task.title, 0, 512))),
    #("revision", json.int(stuck.claim_no)),
    #("stuck", json.string(person_autonomy.aspect_id(stuck.aspect))),
    #("reason", clipped(stuck.reason, limit)),
    // Before the long texts: a message that is cut loses its end.
    #("done", done),
    #("comments", json.preprocessed_array(comments)),
    #("last_result", clipped(stuck.result, limit)),
  ])
}

fn clipped(text: String, limit: Int) -> Json {
  json.string(cut(text, limit))
}

/// Code points, which a message counts: a character of several would pass.
fn cut(text: String, limit: Int) -> String {
  string.to_utf_codepoints(text)
  |> list.take(limit)
  |> string.from_utf_codepoints
}
