//// The public API. A route under `/api/v1` exists only as an entry of `routes`,
//// and `docs/openapi.json` describes each of them; a test compares the two.

import gleam/bytes_tree
import gleam/http.{type Method, Get, Post}
import gleam/http/request.{type Request as HttpRequest} as http_request
import gleam/http/response.{type Response as HttpResponse}
import gleam/list
import gleam/result
import hub/access
import hub/approval_api
import hub/context.{type Context}
import hub/session_api
import hub/sign_in
import hub/tasks_api
import hub/turn_events
import mist
import people.{type Person}
import wisp.{type Request, type Response}

pub type Route {
  Route(
    method: Method,
    /// The segments after `/api/v1`. One in braces takes any value.
    path: List(String),
    run: Run,
  )
}

/// Who serves a route. `run` gets the values of the braces, in path order.
pub type Run {
  /// Wisp. The token is checked before `run`.
  Answer(run: fn(Request, Context, Person, List(String)) -> Response)
  /// Mist, because Wisp cannot stream. `run` checks the token and the method.
  Stream(
    run: fn(HttpRequest(mist.Connection), Context, List(String)) ->
      HttpResponse(mist.ResponseData),
  )
}

pub fn routes() -> List(Route) {
  [
    Route(Post, ["sessions", "{name}", "messages"], Answer(send_message)),
    Route(Get, ["sessions", "{name}"], Answer(read_session)),
    Route(
      Post,
      ["sessions", "{name}", "turns", "{turn_id}", "stop"],
      Answer(stop_turn),
    ),
    Route(Get, ["board"], Answer(read_board)),
    Route(
      Post,
      ["sessions", "{name}", "turns", "{turn_id}", "approvals", "{id}"],
      Answer(answer_card),
    ),
    Route(Get, ["turns", "{turn_id}", "events"], Stream(read_events)),
  ]
}

/// The handler of the server: a streaming route goes to Mist, every other
/// request to `wisp_handler`.
pub fn mist_handler(
  wisp_handler: fn(HttpRequest(mist.Connection)) ->
    HttpResponse(mist.ResponseData),
  context: Context,
) -> fn(HttpRequest(mist.Connection)) -> HttpResponse(mist.ResponseData) {
  fn(request) {
    case stream(http_request.path_segments(request)) {
      Ok(#(run, values)) -> run(request, context, values)
      Error(Nil) -> wisp_handler(request)
    }
  }
}

fn stream(segments: List(String)) {
  case segments {
    ["api", "v1", ..path] ->
      list.find_map(routes(), fn(route) {
        case route.run {
          Stream(run) ->
            values(route.path, path)
            |> result.map(fn(values) { #(run, values) })
          Answer(_) -> Error(Nil)
        }
      })
    _ -> Error(Nil)
  }
}

/// `path` is what follows `/api/v1`. The token is checked before the method.
pub fn handle(
  request: Request,
  context: Context,
  path: List(String),
) -> Response {
  let found =
    list.filter_map(routes(), fn(route) {
      case route.run {
        Answer(run) ->
          values(route.path, path)
          |> result.map(fn(values) { #(route.method, run, values) })
        Stream(_) -> Error(Nil)
      }
    })
  case found {
    [] -> wisp.not_found()
    _ -> {
      use person <- sign_in.require_token(request, context)
      case list.find(found, fn(match) { match.0 == request.method }) {
        Ok(#(_, run, values)) -> run(request, context, person, values)
        Error(Nil) ->
          wisp.method_not_allowed(list.map(found, fn(match) { match.0 }))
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

fn read_events(
  request: HttpRequest(mist.Connection),
  context: Context,
  values: List(String),
) -> HttpResponse(mist.ResponseData) {
  case values {
    [turn_id] -> turn_events.handle(request, context, turn_id)
    _ -> response.new(404) |> response.set_body(mist.Bytes(bytes_tree.new()))
  }
}
