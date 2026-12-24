//// The steps of an engine and of a person around one question.

import gleam/dynamic/decode
import gleam/http
import gleam/json
import gleam/option.{type Option, None, Some}
import hub/context.{type Context}
import hub/router
import hub/send_support
import hub/support.{type Turn}
import pog
import questions
import wisp/simulate

pub const arguments =
  "{\"question\":\"Which month?\",\"options\":[\"November\",\"December\"],\"default\":\"November\",\"wait_minutes\":30}"

/// What `arguments` ask, with a wait of a few seconds.
pub fn draft(wait_seconds: Int) -> questions.Draft {
  questions.Draft(
    text: "Which month?",
    options: ["November", "December"],
    fallback: "November",
    wait_seconds:,
  )
}

/// The engine makes the call.
pub fn ask(
  context: Context,
  turn: Turn,
  call_id: String,
  arguments: String,
) -> #(Int, String) {
  support.call(context, turn, turn.token, "send", "send", [
    #("call_id", json.string(call_id)),
    #("tool", json.string("ask")),
    #("arguments", json.string(arguments)),
  ])
}

pub fn waits(context: Context, turn: Turn, arguments: String) -> Nil {
  assert ask(context, turn, "c1", arguments) == send_support.waiting
  let assert #(200, _) = send_support.wait(context, turn)
  Nil
}

/// The id of the question that the first turn of the session shows.
pub fn card(context: Context, session: String) -> Option(String) {
  let assert #(200, body) = support.read(context, session)
  let id = decode.at(["turn", "question", "id"], decode.string)
  case json.parse(body, decode.at(["messages"], decode.list(id))) {
    Ok([id, ..]) -> Some(id)
    Ok([]) | Error(_) -> None
  }
}

/// The id of the open question of a turn that does not show it yet.
pub fn card_of_open(db: pog.Connection, turn_id: String) -> Option(String) {
  let assert Ok(found) = questions.open(db, turn_id)
  option.map(found, fn(question) { question.id })
}

/// A turn that waits with one question, and the id of it.
pub fn asked(context: Context) -> #(String, Turn, String) {
  let #(session, turn) = send_support.claimed(context)
  waits(context, turn, arguments)
  let assert Some(id) = card(context, session)
  #(session, turn, id)
}

pub fn answer(
  context: Context,
  session: String,
  turn_id: String,
  id: String,
  text: String,
) -> #(Int, String) {
  let path =
    "/api/v1/sessions/"
    <> session
    <> "/turns/"
    <> turn_id
    <> "/questions/"
    <> id
  support.send(
    context,
    support.post(path, support.access_token, "a", [
      #("answer", json.string(text)),
    ]),
  )
}

/// Submits a form of the page in one browser and returns the status.
pub fn submit(
  context: Context,
  session: String,
  turn_id: String,
  id: String,
  text: String,
) -> Int {
  let user = send_support.login(context)
  let page =
    simulate.request(http.Get, "/session/" <> session)
    |> simulate.header("cookie", user)
    |> router.handle(context)
    |> simulate.read_body
  let path =
    "/session/" <> session <> "/turns/" <> turn_id <> "/questions/" <> id
  let response =
    simulate.request(http.Post, path)
    |> simulate.header("cookie", user)
    |> simulate.form_body([
      #("csrf", send_support.hidden(page, "csrf")),
      #("answer", text),
    ])
    |> router.handle(context)
  response.status
}
