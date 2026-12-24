//// The conversation page: the steps of a turn, Stop, the model and the cost,
//// all through the router.

import audit
import gleam/bit_array
import gleam/crypto
import gleam/dict
import gleam/erlang/process
import gleam/http.{Get, Post}
import gleam/http/response
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/uri
import hub/context.{type Context, Context}
import hub/router
import hub/support.{type Turn}
import models
import people
import sessions
import wisp.{type Response}
import wisp/simulate

fn cookie(page: Response, name: String) -> String {
  let assert Ok(header) =
    list.key_filter(page.headers, "set-cookie")
    |> list.find(string.starts_with(_, name))
  let assert Ok(#(value, _)) = string.split_once(header, ";")
  value
}

fn hidden(html: String, name: String) -> String {
  let assert Ok(#(_, rest)) =
    string.split_once(html, "name=\"" <> name <> "\" type=\"hidden\" value=\"")
  let assert Ok(#(value, _)) = string.split_once(rest, "\"")
  value
}

fn get(ctx: Context, path: String, user: String) -> Response {
  simulate.request(Get, path)
  |> simulate.header("cookie", user)
  |> router.handle(ctx)
}

fn page(ctx: Context, path: String, user: String) -> String {
  let response = get(ctx, path, user)
  assert response.status == 200
  simulate.read_body(response)
}

fn post(
  ctx: Context,
  path: String,
  user: String,
  fields: List(#(String, String)),
) -> Response {
  simulate.request(Post, path)
  |> simulate.header("cookie", user)
  |> simulate.form_body(fields)
  |> router.handle(ctx)
}

/// The cookie of the local user.
fn login(ctx: Context) -> String {
  let first = get(ctx, "/", "")
  let guest = cookie(first, "")
  let csrf = hidden(simulate.read_body(first), "csrf")
  let signed =
    post(ctx, "/login", guest, [
      #("csrf", csrf),
      #("token", support.access_token),
    ])
  assert signed.status == 303
  cookie(signed, "")
}

fn record(ctx: Context, turn: Turn, events: List(Json)) -> Nil {
  let body = [#("events", json.preprocessed_array(events))]
  let key = support.fresh("e")
  let assert #(200, _) =
    support.call(ctx, turn, turn.token, "events", key, body)
  Nil
}

fn event(kind: String, fields: List(#(String, Json))) -> Json {
  json.object([#("kind", json.string(kind)), ..fields])
}

fn reply(calls: List(#(String, String, String))) -> Json {
  let calls =
    json.array(calls, fn(call) {
      json.object([
        #("id", json.string(call.0)),
        #("name", json.string(call.1)),
        #("arguments", json.string(call.2)),
      ])
    })
  event("assistant", [#("text", json.string("")), #("tool_calls", calls)])
}

fn started(id: String) -> Json {
  event("started", [#("call_id", json.string(id))])
}

fn result(id: String, content: String) -> Json {
  event("tool_result", [
    #("call_id", json.string(id)),
    #("content", json.string(content)),
  ])
}

fn model_call(ctx: Context, turn: Turn, key: String) -> Int {
  let body = support.model_body(support.model)
  support.call(ctx, turn, turn.token, "model-calls", key, body).0
}

/// The parts appear on the page in this order.
fn in_order(html: String, parts: List(String)) -> Nil {
  case parts {
    [] -> Nil
    [part, ..rest] -> {
      let assert Ok(#(_, after)) = string.split_once(html, part)
        as { "missing or out of order: " <> part }
      in_order(after, rest)
    }
  }
}

pub fn steps_model_and_cost_of_a_turn_test() -> Nil {
  let sends = process.new_subject()
  let provider = support.provider(sends, support.model, fn() { Nil })
  use database <- support.with_database
  let ctx = support.hub(database, Some(provider))
  let user = login(ctx)
  assert string.contains(
    page(ctx, "/", user),
    "Configured model: synthetic-model (profile free)",
  )
  let session = support.fresh("s")
  let turn = support.claimed(ctx, session)
  let path = "/session/" <> session
  let before = page(ctx, path, user)
  assert string.contains(before, "Configured model: synthetic-model")
  assert string.contains(before, "Model: none recorded yet")
  assert string.contains(before, "<a href=\"" <> path <> "\">Refresh</a>")

  assert model_call(ctx, turn, "model-1") == 200
  record(ctx, turn, [
    reply([
      #("c1", "shell<b>", "{\"command\":\"<script>ls</script>\"}"),
      #("c2", "read_file", "{}"),
    ]),
    started("c1"),
  ])
  let running = page(ctx, path, user)
  in_order(running, [
    "Model call: synthetic-model",
    "Tool call: shell&lt;b&gt;",
    "&lt;script&gt;ls&lt;/script&gt;",
    "Started; the result is not there yet.",
    "Tool call: read_file",
    "The result is not there yet.",
  ])
  assert !string.contains(running, "<script>")
  assert !string.contains(running, "shell<b>")

  record(ctx, turn, [
    result("c1", "<img>" <> string.repeat("x", 2000) <> "tail-of-result"),
    result("c2", "second result"),
  ])
  assert model_call(ctx, turn, "model-2") == 200
  record(ctx, turn, [
    reply([#("c3", "second_tool", "{}"), #("c4", "third_tool", "{}")]),
    started("c3"),
  ])
  let later = page(ctx, path, user)
  in_order(later, [
    "Tool call: shell&lt;b&gt;",
    "Result: &lt;img&gt;xxx",
    "(cut: 500 of 2019 characters shown)",
    "Tool call: read_file",
    "Result: second result",
    "Model call: synthetic-model",
    "Tool call: second_tool",
  ])
  assert !string.contains(later, "tail-of-result")
  assert !string.contains(later, "<img>")
  assert string.contains(later, "Model: synthetic-model")
  assert string.contains(later, "Cost: settled $0.000240, held $0.000000")
  assert string.contains(
    later,
    "Conversation total: settled $0.000240, held $0.000000",
  )
  assert !string.contains(later, "microdollars")

  let assert Ok(_) =
    sessions.stop_turn(ctx.turns, session_id: session, turn_id: turn.id)
  let assert #(200, _) =
    support.call(ctx, turn, turn.token, "stopped", "stopped", [])
  let ended = page(ctx, path, user)
  in_order(ended, [
    "Tool call: second_tool",
    "No result: the outcome is unknown.",
    "Tool call: third_tool",
    "No result was recorded.",
  ])
  assert !string.contains(ended, "not there yet")
  assert !string.contains(ended, ">Refresh</a>")
}

/// The settings may change later: the turn keeps the model that answered.
pub fn a_turn_names_the_model_that_answered_test() -> Nil {
  let sends = process.new_subject()
  let provider = support.provider(sends, support.model, fn() { Nil })
  use database <- support.with_database
  let ctx = support.hub(database, Some(provider))
  let user = login(ctx)
  let session = support.fresh("s")
  let turn = support.claimed(ctx, session)
  assert model_call(ctx, turn, "model-1") == 200
  let later = Context(..ctx, model: "<later-model>")
  let html = page(later, "/session/" <> session, user)
  assert string.contains(html, "Model: synthetic-model")
  assert string.contains(html, "Configured model: &lt;later-model&gt;")
  assert !string.contains(html, "<later-model>")
  let assert Ok(_) =
    sessions.stop_turn(ctx.turns, session_id: session, turn_id: turn.id)
  Nil
}

pub fn a_model_call_without_an_answer_is_held_test() -> Nil {
  let lost =
    models.provider(fn(_) {
      Error(models.Interrupted(failure: models.Lost("timeout")))
    })
  use database <- support.with_database
  let ctx = support.hub(database, Some(lost))
  let user = login(ctx)
  let session = support.fresh("s")
  let turn = support.claimed(ctx, session)
  assert model_call(ctx, turn, "model-1") == 502
  let path = "/session/" <> session
  let html = page(ctx, path, user)
  assert string.contains(
    html,
    "Model call to synthetic-model: no answer recorded yet.",
  )
  assert string.contains(html, "Cost: settled $0.000000, held $0.003")
  let assert Ok(_) =
    sessions.stop_turn(ctx.turns, session_id: session, turn_id: turn.id)
  let assert #(200, _) =
    support.call(ctx, turn, turn.token, "stopped", "stopped", [])
  assert string.contains(
    page(ctx, path, user),
    "Model call to synthetic-model: the outcome is unknown.",
  )
}

pub fn documents_and_approval_decisions_are_steps_test() -> Nil {
  use db <- support.with_database
  let ctx = support.hub(db, None) |> support.comparing
  let user = login(ctx)
  let #(name, _) = support.document(ctx)
  let session = support.fresh("s")
  let turn = support.claimed(ctx, session)
  let tool = support.tool_body("atlas.read", name)
  let assert #(200, _) =
    support.call(ctx, turn, turn.token, "tool-calls", "t", tool)
  let decided = fn(kind, person) {
    let facts =
      dict.from_list([
        #("tool", audit.Code("send")),
        #("person", audit.Code(person)),
      ])
    let assert Ok(Nil) =
      audit.record(db, audit.Event(turn_id: turn.id, kind:, facts:))
    Nil
  }
  decided("approval.requested", people.local_user.id)
  decided("approval.approved", people.local_user.id)
  decided("approval.denied", "somebody-else")
  in_order(page(ctx, "/session/" <> session, user), [
    "Document read: " <> name,
    "Approval asked: send",
    "Approved by you: send",
    "Denied by somebody-else: send",
  ])
  let assert Ok(_) =
    sessions.stop_turn(ctx.turns, session_id: session, turn_id: turn.id)
  Nil
}

pub fn the_stop_button_stops_the_turn_of_its_owner_test() -> Nil {
  use database <- support.with_database
  let ctx = support.hub(database, None)
  let user = login(ctx)
  let session = support.fresh("s")
  let other = support.fresh("s")
  let turn = support.claimed(ctx, session)
  let path = "/session/" <> session
  let stop = path <> "/turns/" <> turn.id <> "/stop"
  let html = page(ctx, path, user)
  assert string.contains(html, "action=\"" <> stop <> "\"")
  assert string.contains(html, ">Stop</button>")
  let csrf = [#("csrf", hidden(html, "csrf"))]

  assert post(ctx, stop, user, []).status == 403
  assert post(ctx, stop, user, [#("csrf", "wrong")]).status == 403
  assert post(ctx, stop, "", csrf).status == 401
  assert get(ctx, stop, user).status == 405
  let foreign = "/session/" <> other <> "/turns/" <> turn.id <> "/stop"
  let refused = post(ctx, foreign, user, csrf)
  assert refused.status == 404
  assert simulate.read_body(refused) == "{\"error\":\"unknown_turn\"}"
  let unknown = path <> "/turns/nothing/stop"
  assert post(ctx, unknown, user, csrf).status == 404
  assert support.states(ctx, session) == [sessions.Running]

  let stopped = post(ctx, stop, user, csrf)
  assert stopped.status == 303
  assert response.get_header(stopped, "location") == Ok(path)
  assert support.states(ctx, session) == [sessions.Stopping]
  let stopping = page(ctx, path, user)
  assert !string.contains(stopping, "/stop\"")
  assert string.contains(stopping, ">Refresh</a>")
  let assert #(200, _) =
    support.call(ctx, turn, turn.token, "stopped", "stopped", [])
  assert !string.contains(page(ctx, path, user), "/stop\"")
}

/// A person of a company, signed in through the routes.
fn company_user(ctx: Context) -> #(Context, String) {
  let subject = crypto.strong_random_bytes(8) |> bit_array.base16_encode
  let word = people.Confirmed(subject:, name: "Ada", refresh_token: None)
  let provider =
    people.custom_provider(
      issuer: "https://login.example",
      sign_in_url: fn(attempt) {
        Ok(
          "https://login.example/?state="
          <> uri.percent_encode(people.attempt_state(attempt)),
        )
      },
      exchange: fn(_, _) { Ok(word) },
      refresh: fn(_, _) { Ok(word) },
    )
  let ctx = Context(..ctx, company: Some(provider))
  let begun = get(ctx, "/login/company", "")
  let assert Ok(address) = response.get_header(begun, "location")
  let assert Ok(#(_, state)) = string.split_once(address, "state=")
  let back =
    get(
      ctx,
      "/auth/callback?code=good&state=" <> state,
      cookie(begun, "__Host-kumoren_attempt"),
    )
  assert back.status == 303
  #(ctx, cookie(back, "__Host-kumoren="))
}

pub fn another_person_does_not_stop_the_turn_test() -> Nil {
  use database <- support.with_database
  let base = support.hub(database, None)
  let #(ctx, ann) = company_user(base)
  let #(_, bob) = company_user(base)
  let name = support.fresh("s")
  let csrf = fn(user) { hidden(page(ctx, "/", user), "csrf") }
  let key = string.repeat("A", 64)
  let asked =
    post(ctx, "/ask", ann, [
      #("csrf", csrf(ann)),
      #("id", name),
      #("key", key),
      #("question", "Hello"),
    ])
  assert asked.status == 303
  let path = "/session/" <> name
  let assert Ok(#(_, rest)) =
    string.split_once(page(ctx, path, ann), path <> "/turns/")
  let assert Ok(#(turn_id, _)) = string.split_once(rest, "/stop\"")
  let stop = path <> "/turns/" <> turn_id <> "/stop"
  let refused = post(ctx, stop, bob, [#("csrf", csrf(bob))])
  assert refused.status == 404
  assert simulate.read_body(refused) == "{\"error\":\"unknown_session\"}"
  // A waiting turn stops at once.
  assert post(ctx, stop, ann, [#("csrf", csrf(ann))]).status == 303
  assert string.contains(page(ctx, path, ann), "Stopped.")
}

pub fn the_stylesheet_is_the_hubs_own_test() -> Nil {
  use database <- support.with_database
  let ctx = support.hub(database, None)
  let style = get(ctx, "/style.css", "")
  assert style.status == 200
  assert response.get_header(style, "content-type")
    == Ok("text/css; charset=utf-8")
  assert string.contains(simulate.read_body(style), "body")
  let home = get(ctx, "/", "")
  let assert Ok(csp) = response.get_header(home, "content-security-policy")
  assert string.contains(csp, "style-src 'self'")
  assert string.contains(simulate.read_body(home), "href=\"/style.css\"")
}
