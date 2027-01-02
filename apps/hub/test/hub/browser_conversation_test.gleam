//// A signed-in browser reads a conversation and stops a turn through the API.

import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http.{Get, Post}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import history
import hub/api_session_support.{type Browser}
import hub/context.{type Context, Context}
import hub/history_wire
import hub/support.{type Turn}
import identity
import models
import sessions
import wisp/simulate

fn read(context: Context, browser: Browser, path: String) -> String {
  let assert #(200, body) =
    support.send(context, api_session_support.ask(browser, Get, path))
  body
}

pub fn a_correction_is_read_once_and_the_draft_stays_private_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let user = api_session_support.sign_in(context)
  let name = support.fresh("compare")
  let path = "/api/v1/sessions/" <> name
  let send = fn(key, text) {
    support.post(path <> "/messages", "", key, [#("text", json.string(text))])
    |> api_session_support.with_cookie(user.cookie)
    |> api_session_support.with_key(user.form_key)
    |> support.send(context, _)
  }
  assert send("first", name).0 == 202
  assert send("first", name).0 == 202
  let #(claim_key, body) = support.claim_until(context, name, 1000)
  let id = support.text_of(body, "turn_id")
  let token = support.text_of(body, "token")
  let turn = support.Turn(id, token, claim_key)
  let follow = "Why " <> name <> "?"
  assert send("", follow).0 == 422
  assert send("bad key", follow).0 == 422
  assert send("next", follow).0 == 202
  assert send("next", follow).0 == 202
  assert send("next", "Different").0 == 409
  let corrections = fn() {
    let field = decode.at(["correction_read"], decode.optional(decode.bool))
    json.parse(
      read(context, user, path),
      decode.at(["messages"], decode.list(field)),
    )
  }
  assert corrections() == Ok([None, Some(False)])
  let assert Ok([_, waiting]) =
    sessions.read_session(context.turns, session_id: name)
  let event =
    json.object([
      #("kind", json.string("user")),
      #("sequence", json.int(waiting.sequence)),
      #("text", json.string(follow)),
    ])
  let assert #(200, _) =
    support.call(context, turn, token, "events", "edit", [
      #("events", json.preprocessed_array([event])),
    ])
  assert corrections() == Ok([None, Some(True)])
  let assert Ok(grant) =
    identity.verify_turn_token(context.turn_key, context.clock, token, id)
  let assert Ok(_) =
    sessions.complete_turn(
      context.turns,
      id,
      grant.claim_number,
      "done",
      "<draft>",
    )
  assert send("next", follow).0 == 202
  assert corrections() == Ok([None, Some(True)])
  assert string.contains(
    read(context, user, path),
    "\"private_draft\":\"<draft>\"",
  )
  use cookie <- list.each(["", user.cookie <> "x"])
  let request =
    simulate.request(Get, path) |> api_session_support.with_cookie(cookie)
  assert support.send(context, request)
    == #(401, "{\"error\":\"unauthorized\"}")
}

fn model_call(context: Context, turn: Turn, key: String) -> Int {
  let body = support.model_body(support.model)
  support.call(context, turn, turn.token, "model-calls", key, body).0
}

/// Both the conversation and its only turn report the money.
fn costs(body: String, settled: Int, held: Int) -> Nil {
  let cost = {
    use paid <- decode.field("settled_micro", decode.int)
    use reserved <- decode.field("held_micro", decode.int)
    decode.success(#(paid, reserved))
  }
  assert json.parse(body, decode.at(["cost"], cost)) == Ok(#(settled, held))
  let turn = decode.at(["turn", "cost"], cost)
  assert json.parse(body, decode.at(["messages"], decode.list(turn)))
    == Ok([#(settled, held)])
}

/// A change of settings does not rewrite the model, its steps or their price.
pub fn steps_model_and_cost_of_a_turn_test() -> Nil {
  let provider =
    support.provider(process.new_subject(), support.model, fn() { Nil })
  use database <- support.with_database
  let context = support.hub(database, Some(provider))
  let user = api_session_support.sign_in(context)
  let agents = read(context, user, "/api/v1/agents")
  assert support.text_of(agents, "model") == support.model
  assert support.text_of(agents, "profile") == "free"
  let session = support.fresh("s")
  let turn = support.claimed(context, session)
  let path = "/api/v1/sessions/" <> session
  assert string.contains(read(context, user, path), "\"models\":[]")

  assert model_call(context, turn, "model-1") == 200
  let arguments = "{\"command\":\"<script>ls</script>\"}"
  let events =
    history_wire.messages([
      history.ModelReply("", "", [
        history.ToolCall("c1", "shell<b>", arguments),
        history.ToolCall("c2", "read_file", "{}"),
      ]),
      history.ToolResult(
        "c1",
        "<img>" <> string.repeat("x", 2000) <> "tail-of-result",
        None,
      ),
      history.ToolResult("c2", "second result", None),
    ])
  let assert #(200, _) =
    support.call(context, turn, turn.token, "events", "first", [
      #("events", events),
    ])
  assert model_call(context, turn, "model-2") == 200
  let events =
    history_wire.messages([
      history.ModelReply("", "", [history.ToolCall("c3", "second_tool", "{}")]),
    ])
  let assert #(200, _) =
    support.call(context, turn, turn.token, "events", "second", [
      #("events", events),
    ])

  let later = Context(..context, model: "<later-model>")
  let agents = read(later, user, "/api/v1/agents")
  assert support.text_of(agents, "model") == "<later-model>"
  let body = read(later, user, path)
  assert string.contains(body, "\"models\":[\"synthetic-model\"]")
  assert !string.contains(body, "<later-model>")
  costs(body, 240, 0)
  assert string.contains(body, "\"step_count\":5")
  let body = read(later, user, "/api/v1/turns/" <> turn.id <> "/steps")
  let kind = decode.at(["kind"], decode.string)
  assert json.parse(body, decode.at(["steps"], decode.list(kind)))
    == Ok(["model_call", "tool_call", "tool_call", "model_call", "tool_call"])
  assert string.contains(body, "shell<b>")
  assert string.contains(body, json.to_string(json.string(arguments)))
  assert string.contains(body, "<img>xxx")
  assert string.contains(body, "(cut: 500 of 2019 characters shown)")
  assert !string.contains(body, "tail-of-result")
  assert string.contains(body, "second result")
  assert string.contains(body, "second_tool")
  let assert Ok(_) =
    sessions.stop_turn(context.turns, session_id: session, turn_id: turn.id)
  let assert #(200, _) =
    support.call(context, turn, turn.token, "stopped", "stopped", [])
  Nil
}

pub fn a_model_call_without_an_answer_is_held_test() -> Nil {
  let lost =
    models.provider(fn(_) {
      Error(models.Interrupted(failure: models.Lost("timeout")))
    })
  use database <- support.with_database
  let context = support.hub(database, Some(lost))
  let user = api_session_support.sign_in(context)
  let session = support.fresh("s")
  let turn = support.claimed(context, session)
  assert model_call(context, turn, "model-1") == 502
  let path = "/api/v1/sessions/" <> session
  let running = read(context, user, path)
  costs(running, 0, 9117)
  let steps = "/api/v1/turns/" <> turn.id <> "/steps"
  let called = read(context, user, steps)
  assert string.contains(called, "\"outcome\":\"not_yet\"")
  let assert Ok(_) =
    sessions.stop_turn(context.turns, session_id: session, turn_id: turn.id)
  let assert #(200, _) =
    support.call(context, turn, turn.token, "stopped", "stopped", [])
  let called = read(context, user, steps)
  assert string.contains(called, "\"outcome\":\"unknown\"")
  costs(read(context, user, path), 0, 9117)
}

fn stop(context: Context, browser: Browser, path: String) -> #(Int, String) {
  api_session_support.ask(browser, Post, path)
  |> api_session_support.with_key(browser.form_key)
  |> support.send(context, _)
}

pub fn a_browser_can_stop_only_its_own_turn_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let user = api_session_support.sign_in(context)
  let session = support.fresh("s")
  let turn = support.claimed(context, session)
  let path = "/api/v1/sessions/" <> session
  let suffix = "/turns/" <> turn.id <> "/stop"
  let target = path <> suffix
  let request = api_session_support.ask(user, Post, target)
  let refused = #(403, "{\"error\":\"invalid_form_key\"}")
  assert support.send(context, request) == refused
  assert support.send(context, api_session_support.with_key(request, "wrong"))
    == refused
  let anonymous =
    simulate.request(Post, target)
    |> api_session_support.with_key(user.form_key)
  assert support.send(context, anonymous)
    == #(401, "{\"error\":\"unauthorized\"}")
  assert support.send(context, api_session_support.ask(user, Get, target)).0
    == 405
  let foreign = "/api/v1/sessions/" <> support.fresh("s") <> suffix
  let unknown = #(404, "{\"error\":\"unknown_turn\"}")
  assert stop(context, user, foreign) == unknown
  assert stop(context, user, path <> "/turns/nothing/stop") == unknown
  assert support.states(context, session) == [sessions.Running]

  assert stop(context, user, target) == #(200, "{\"state\":\"stopping\"}")
  assert support.states(context, session) == [sessions.Stopping]
  assert string.contains(read(context, user, path), "\"state\":\"stopping\"")
  let assert #(200, _) =
    support.call(context, turn, turn.token, "stopped", "stopped", [])
  assert string.contains(read(context, user, path), "\"state\":\"stopped\"")
}

pub fn another_person_does_not_stop_the_turn_test() -> Nil {
  use database <- support.with_database
  let base = support.hub(database, None)
  let #(_, ann, _) = api_session_support.company(base, "Ann")
  let #(context, bob, _) = api_session_support.company(base, "Bob")
  let name = support.fresh("s")
  let request =
    api_session_support.message(ann, name, "Hello")
    |> api_session_support.with_key(ann.form_key)
  let assert #(202, _) = support.send(context, request)
  let path = "/api/v1/sessions/" <> name
  let id = decode.at(["turn", "turn_id"], decode.string)
  let assert Ok([turn_id]) =
    json.parse(
      read(context, ann, path),
      decode.at(["messages"], decode.list(id)),
    )
  let target = path <> "/turns/" <> turn_id <> "/stop"
  let absent = #(404, "{\"error\":\"unknown_session\"}")
  assert support.send(context, api_session_support.ask(bob, Get, path))
    == absent
  assert stop(context, bob, target) == absent
  assert string.contains(read(context, ann, path), "\"state\":\"running\"")
  // The turn has not been claimed yet: the owner's stop takes effect at once.
  assert stop(context, ann, target) == #(200, "{\"state\":\"stopped\"}")
  assert string.contains(read(context, ann, path), "\"state\":\"stopped\"")
}
