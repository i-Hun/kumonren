//// Conversations of people for the tests of the list, and its calls. The token
//// of the API is that of the local user, so a call of somebody else goes to
//// the function of the route.

import gleam/bit_array
import gleam/http.{type Method, Delete, Get, Put}
import gleam/http/request as http_request
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/context.{type Context}
import hub/openapi
import hub/public_api
import hub/support
import people.{type Person}
import sessions
import wisp.{type Request}
import wisp/simulate

pub const unknown = #(404, "{\"error\":\"unknown_session\"}")

/// A stored message without a turn, so that nothing waits for an engine. The
/// answer is the id of the session.
pub fn say(
  context: Context,
  person: Person,
  team: Option(String),
  name: String,
  text: String,
) -> String {
  let new_id = support.fresh("id")
  let assert Ok(session_id) = case team, person == people.local_user {
    Some(team), _ ->
      context.conversations.open_team(person.id, team, name, new_id)
    None, False -> context.conversations.open(person.id, name, new_id)
    None, True -> Ok(name)
  }
  message(context, session_id, text)
  session_id
}

/// The same message again is stored once.
pub fn message(context: Context, session_id: String, text: String) -> Nil {
  let assert Ok(_) =
    sessions.accept_message(
      sessions.postgres(context.database),
      session_id:,
      request_key: string.slice(bit_array.base16_encode(<<text:utf8>>), 0, 60),
      text:,
      sandbox_name: "local",
    )
  Nil
}

pub fn call(
  context: Context,
  person: Person,
  method: Method,
  template: String,
  values: List(String),
  request: Request,
) -> #(Int, String) {
  let assert Ok(public_api.Route(run: public_api.Answer(run), ..)) =
    list.find(public_api.routes(), fn(route) {
      route.method == method && string.join(route.path, "/") == template
    })
  let response =
    run(http_request.set_method(request, method), context, person, values)
  #(response.status, simulate.read_body(response))
}

pub fn rename(
  context: Context,
  person: Person,
  name: String,
  title: String,
) -> #(Int, String) {
  call(
    context,
    person,
    Put,
    "sessions/{name}/title",
    [name],
    titled(simulate.request(Put, "/"), title),
  )
}

pub fn titled(request: Request, title: String) -> Request {
  simulate.json_body(request, json.object([#("title", json.string(title))]))
}

pub fn remove(
  context: Context,
  person: Person,
  name: String,
) -> #(Int, String) {
  let request = simulate.request(Delete, "/")
  call(context, person, Delete, "sessions/{name}", [name], request)
}

/// What one entry of the list says.
pub type Shown {
  Shown(name: String, team: Option(String), title: String)
}

pub type Page {
  Page(shown: List(Shown), next: Option(String), body: String)
}

pub fn page(context: Context, person: Person, cursor: Option(String)) -> Page {
  let assert #(200, body) = listed(context, person, cursor)
  let answer = openapi.parse(body)
  let assert Some(entries) = openapi.items(openapi.at(answer, ["sessions"]))
  let shown =
    list.map(entries, fn(entry) {
      let assert openapi.Text(name) = openapi.at(entry, ["name"])
      let assert openapi.Text(title) = openapi.at(entry, ["title"])
      Shown(name, optional(openapi.at(entry, ["team"])), title)
    })
  Page(shown, optional(openapi.at(answer, ["next_cursor"])), body)
}

pub fn listed(
  context: Context,
  person: Person,
  cursor: Option(String),
) -> #(Int, String) {
  let query = case cursor {
    Some(cursor) -> [#("cursor", cursor)]
    None -> []
  }
  let request = simulate.request(Get, "/") |> http_request.set_query(query)
  call(context, person, Get, "sessions", [], request)
}

fn optional(value: openapi.Value) -> Option(String) {
  case value {
    openapi.Text(text) -> Some(text)
    openapi.Null -> None
    openapi.Object(_)
    | openapi.Array(_)
    | openapi.Integer(_)
    | openapi.Number(_)
    | openapi.Flag(_) -> panic as "neither a text nor null"
  }
}

/// Runs when the hub has just read whose the conversations are.
pub fn after_owners(context: Context, run: fn() -> Nil) -> Context {
  let of_all = fn() {
    let found = context.conversations.of_all()
    run()
    found
  }
  context.Context(
    ..context,
    conversations: context.Conversations(..context.conversations, of_all:),
  )
}
