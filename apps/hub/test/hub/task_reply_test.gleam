//// Comments from the engine go to the card of its live turn, not the inbox.

import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/context.{type Context}
import hub/delegation_support as turns
import hub/send_support
import hub/support.{type Turn}
import hub/team_board_support as board
import people
import sessions
import task_comments
import tasks

fn post(
  context: Context,
  turn: Turn,
  call: String,
  fields: List(#(String, String)),
) -> #(Int, String) {
  let arguments =
    json.object(list.map(fields, fn(pair) { #(pair.0, json.string(pair.1)) }))
  support.call(context, turn, turn.token, "send", "send-" <> call, [
    #("call_id", json.string(call)),
    #("tool", json.string("task_comment")),
    #("arguments", json.string(json.to_string(arguments))),
  ])
}

pub fn the_engine_replies_to_its_team_task_once_without_steering_itself_test() -> Nil {
  use world <- board.with_world
  let turns.Lead(task:, turn:, ..) = turns.lead(world)
  let say = fn(text) { post(world.context, turn, "one", [#("text", text)]) }
  let sent = say("Using the revised estimate.")
  assert send_support.content(sent) == "Comment posted."
  assert say("Using the revised estimate.") == sent
  assert say("Different") != sent
  let assert Ok([comment]) =
    task_comments.list(world.database, "team/" <> world.team, task)
  assert comment.kind == "agent"
  assert comment.author == "agent"
  assert comment.turn_id == Some(turn.id)
  assert comment.text == "Using the revised estimate."
  let assert #(200, steering) =
    support.call(world.context, turn, turn.token, "steering", "steering", [])
  assert json.parse(
      steering,
      decode.at(["messages"], decode.list(decode.dynamic)),
    )
    == Ok([])
  board.complete(world, turn, "Finished")
}

pub fn only_the_live_engine_can_post_and_handoff_replays_the_same_call_test() -> Nil {
  use world <- board.with_world
  let lead = turns.lead(world)
  let say = fn(turn, call) {
    post(world.context, turn, call, [#("text", "Started.")])
  }
  let sent = say(lead.turn, "one")
  assert send_support.content(sent) == "Comment posted."
  let assert Ok(Nil) = sessions.release_claim(world.database, lead.turn.id, 1)
  let #(resumed, _) = turns.take(world.context, lead.title)
  assert resumed.id == lead.turn.id
  assert say(lead.turn, "late") == #(409, "{\"error\":\"claim_lost\"}")
  assert say(resumed, "one") == sent
  let assert Ok([comment]) =
    task_comments.list(world.database, "team/" <> world.team, lead.task)
  assert comment.text == "Started."
  turns.finish(world.context, resumed, "Finished")
}

pub fn a_turn_cannot_choose_another_card_or_author_test() -> Nil {
  use world <- board.with_world
  let lead = turns.lead(world)
  let other = turns.lead(world)
  let fields = [#("text", "No")]
  let say = fn(id, field) {
    post(world.context, lead.turn, id, [field, ..fields])
    |> send_support.content
  }
  assert string.starts_with(say("cross", #("task", other.task)), "Not posted")
  assert string.starts_with(
    say("spoof", #("author", world.bo.id)),
    "Not posted",
  )
  let board_id = "team/" <> world.team
  assert task_comments.list(world.database, board_id, lead.task) == Ok([])
  assert task_comments.list(world.database, board_id, other.task) == Ok([])
  let assert Ok(_) = tasks.release(world.context.tasks, board_id, lead.task, 1)
  let stale = post(world.context, lead.turn, "late", fields)
  assert string.starts_with(send_support.content(stale), "Not posted")
  assert task_comments.list(world.database, board_id, lead.task) == Ok([])
  board.complete(world, lead.turn, "Released")
  board.complete(world, other.turn, "Done")
}

fn started(context: Context, turn: Turn, title: String) -> String {
  let act = fn(action, field, value) {
    support.call(context, turn, turn.token, "tasks", support.fresh("k"), [
      #("action", json.string(action)),
      #(field, json.string(value)),
    ])
  }
  let assert #(200, body) = act("add", "title", title)
  let id = board.text(body, ["task", "id"])
  let assert #(200, _) = act("start", "task", id)
  id
}

pub fn a_personal_reply_names_one_task_started_by_this_turn_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let turn = support.claimed(context, support.fresh("plan"))
  let first = started(context, turn, "Estimate")
  let second = started(context, turn, "Forecast")
  let say = fn(id, task) {
    post(context, turn, id, [#("task", task), #("text", "Ready to check")])
    |> send_support.content
  }
  assert say("one", second) == "Comment posted."
  assert string.contains(say("one", first), "other arguments")
  let ambiguous = post(context, turn, "two", [#("text", "Neither")])
  assert string.starts_with(send_support.content(ambiguous), "Not posted")
  let board = "person/" <> people.local_user.id
  assert task_comments.list(database, board, first) == Ok([])
  let assert Ok([reply]) = task_comments.list(database, board, second)
  assert reply.text == "Ready to check"
  assert reply.turn_id == Some(turn.id)
  let other = support.claimed(context, support.fresh("another"))
  let wrong = post(context, other, "three", [#("task", first), #("text", "No")])
  assert string.starts_with(send_support.content(wrong), "Not posted")
  assert task_comments.list(database, board, first) == Ok([])
  turns.finish(context, turn, "Finished")
  turns.finish(context, other, "Finished")
}
