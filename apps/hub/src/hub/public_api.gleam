//// The public API. A route under `/api/v1` exists only as an entry of `routes`,
//// and `docs/openapi.json` describes each of them; a test compares the two.

import gleam/http.{type Method, Get, Post}
import gleam/list
import gleam/result
import hub/access
import hub/approval_api
import hub/context.{type Context}
import hub/session_api
import hub/sign_in
import hub/tasks_api
import people.{type Person}
import wisp.{type Request, type Response}

pub type Route {
  Route(
    method: Method,
    /// The segments after `/api/v1`. One in braces takes any value.
    path: List(String),
    /// Gets those values, in the order of the path.
    run: fn(Request, Context, Person, List(String)) -> Response,
  )
}

pub fn routes() -> List(Route) {
  [
    Route(Post, ["sessions", "{name}", "messages"], send_message),
    Route(Get, ["sessions", "{name}"], read_session),
    Route(Post, ["sessions", "{name}", "turns", "{turn_id}", "stop"], stop_turn),
    Route(Get, ["board"], read_board),
    Route(
      Post,
      ["sessions", "{name}", "turns", "{turn_id}", "approvals", "{id}"],
      answer_card,
    ),
  ]
}

/// `path` is what follows `/api/v1`. The token is checked before the method.
pub fn handle(
  request: Request,
  context: Context,
  path: List(String),
) -> Response {
  let found =
    list.filter_map(routes(), fn(route) {
      values(route.path, path) |> result.map(fn(values) { #(route, values) })
    })
  case found {
    [] -> wisp.not_found()
    _ -> {
      use person <- sign_in.require_token(request, context)
      case
        list.find(found, fn(match) { { match.0 }.method == request.method })
      {
        Ok(#(route, values)) -> route.run(request, context, person, values)
        Error(Nil) ->
          wisp.method_not_allowed(
            list.map(found, fn(match) { { match.0 }.method }),
          )
      }
    }
  }
}

fn values(
  template: List(String),
  path: List(String),
) -> Result(List(String), Nil) {
  case template, path {
    [], [] -> Ok([])
    ["{" <> _, ..template], [value, ..path] ->
      values(template, path) |> result.map(list.prepend(_, value))
    [expected, ..template], [given, ..path] if expected == given ->
      values(template, path)
    _, _ -> Error(Nil)
  }
}

fn send_message(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [name] -> {
      use session_id <- access.open_conversation(context, person, name)
      session_api.accept_message(request, context, session_id, person.id)
    }
    _ -> wisp.not_found()
  }
}

fn read_session(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [name] -> {
      use session_id <- access.require_conversation(context, person, name)
      session_api.read_session(context, session_id, name)
    }
    _ -> wisp.not_found()
  }
}

fn stop_turn(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [name, turn_id] -> {
      use session_id <- access.require_conversation(context, person, name)
      session_api.stop_turn(context, session_id, turn_id)
    }
    _ -> wisp.not_found()
  }
}

fn read_board(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  tasks_api.board(context, person.id)
}

fn answer_card(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [name, turn_id, id] -> {
      use session_id <- access.require_conversation(context, person, name)
      approval_api.answer(
        request,
        context,
        approval_api.Answer(person.id, session_id, turn_id, id),
      )
    }
    _ -> wisp.not_found()
  }
}
