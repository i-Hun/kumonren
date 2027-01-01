//// The conversation of a shared thread takes in only what was written in that
//// thread, and every other way to write there is refused.

import gleam/bit_array
import gleam/http.{type Method, Delete, Get, Post, Put}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/api_session_support.{type Browser} as browser
import hub/context.{type Context}
import hub/mattermost_shared_support.{type Shared} as chat
import hub/mattermost_support.{type Person}
import hub/message_intake
import hub/router
import hub/support
import people
import sessions
import wisp/simulate

const refused = #(409, "{\"error\":\"not_allowed\"}")

/// The conversation of a mention that the local user wrote, and its turn.
fn asked(
  shared: Shared,
  request: String,
) -> #(Person, String, support.Turn, fn() -> Nil) {
  let person = mattermost_support.linked_to(shared.hub, people.local_user.id)
  let post = chat.post(person, "", "@kumonren " <> request)
  chat.pass(shared, [post])
  let #(turn, _) = chat.claim(shared, request)
  #(person, chat.session(shared, person, post.id), turn, fn() {
    chat.pass(shared, [post])
  })
}

fn web(
  context: Context,
  from: Browser,
  method: Method,
  path: String,
  body: Json,
) -> #(Int, String) {
  let response =
    browser.ask(from, method, path)
    |> browser.with_key(from.form_key)
    |> simulate.header("idempotency-key", support.fresh("key"))
    |> simulate.json_body(body)
    |> router.handle(context)
  #(response.status, simulate.read_body(response))
}

fn every_door_is_closed(context: Context, session: String) -> Nil {
  let from = browser.sign_in(context)
  let path = "/api/v1/sessions/" <> session
  let text = json.object([#("text", json.string("only for the agent"))])
  let model = json.object([#("model", json.string(support.model))])
  assert web(context, from, Post, path <> "/messages", text) == refused
  assert web(context, from, Post, path <> "/retry", json.object([])) == refused
  assert web(context, from, Put, path <> "/settings", model) == refused
  let none = json.object([])
  let order = json.object([#("sequences", json.array([1], json.int))])
  assert web(context, from, Post, path <> "/undo", none) == refused
  assert web(context, from, Post, path <> "/compact", none) == refused
  assert web(context, from, Delete, path <> "/messages/1", none) == refused
  assert web(context, from, Put, path <> "/queue", order) == refused
  let file =
    browser.ask(from, Post, path <> "/files?name=private.txt")
    |> browser.with_key(from.form_key)
    |> simulate.header("content-type", "application/octet-stream")
    |> simulate.bit_array_body(bit_array.from_string("private"))
    |> router.handle(context)
  assert #(file.status, simulate.read_body(file)) == refused
  // What the hub itself may write into an ordinary conversation.
  use selection <- list.each([
    message_intake.Operator,
    message_intake.Interactive(None),
    message_intake.Interactive(Some(support.model)),
    message_intake.Scheduled(support.fresh("trigger"), 1),
    message_intake.LoopTick(support.fresh("trigger"), 1),
    message_intake.Board(support.fresh("task"), 1, "person"),
    message_intake.Wake(support.fresh("wake")),
    message_intake.Notice(1, "origin"),
    message_intake.Cards([], []),
  ])
  assert context.accept_with_choice(
      session,
      support.fresh("key"),
      "only for the agent",
      people.local_user.id,
      message_intake.Automation(selection),
    )
    == Error(sessions.SharedConversation)
}

pub fn nothing_reaches_a_shared_conversation_but_its_thread_test() -> Nil {
  use shared <- chat.shared
  let context = shared.hub.context
  let #(_, session, turn, pass) = asked(shared, support.fresh("question"))
  let read = fn() {
    let assert Ok(entries) =
      sessions.read_session(context.turns, session_id: session)
    entries
  }
  // While the turn works, and after it has ended.
  let before = read()
  every_door_is_closed(context, session)
  assert read() == before
  mattermost_support.finish(shared.hub, turn)
  pass()
  let before = read()
  every_door_is_closed(context, session)
  assert read() == before
  let assert [#(_, said)] = chat.sent(shared)
  assert string.contains(said, "the answer")
}

pub fn a_shared_conversation_names_its_channel_and_its_request_test() -> Nil {
  use shared <- chat.shared
  let context = shared.hub.context
  let request = support.fresh("compare the offers")
  let #(_, session, turn, _) = asked(shared, request)
  mattermost_support.finish(shared.hub, turn)
  let from = browser.sign_in(context)
  let get = fn(path) {
    browser.ask(from, Get, path)
    |> router.handle(context)
    |> simulate.read_body
  }
  let channel = "\"channel\":\"" <> shared.room.name <> "\""
  let listed = get("/api/v1/sessions")
  assert string.contains(listed, "\"title\":\"" <> request <> "\"," <> channel)
  assert string.contains(get("/api/v1/sessions/" <> session), channel)
  // An ordinary conversation has none.
  let own = support.fresh("own")
  let assert Ok(_) =
    context.accept_message(own, support.fresh("key"), "hi", "local")
  assert string.contains(get("/api/v1/sessions/" <> own), "\"channel\":null")
}
