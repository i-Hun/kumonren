//// The public API. A route under `/api/v1` exists only as an entry of `routes`,
//// and `docs/openapi.json` describes each of them; a test compares the two.

import gleam/bytes_tree
import gleam/http.{type Method, Delete, Get, Post, Put}
import gleam/http/request.{type Request as HttpRequest} as http_request
import gleam/http/response.{type Response as HttpResponse}
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import hub/access
import hub/approval_api
import hub/context.{type Context}
import hub/file_api
import hub/reply
import hub/session_api
import hub/sign_in
import hub/skill_access_api
import hub/skill_proposals_api
import hub/skills_api
import hub/tasks_api
import hub/turn_events
import mist
import people.{type Person}
import sessions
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
  list.append(file_routes(), [
    Route(Post, ["sessions", "{name}", "messages"], personal(send_message)),
    Route(Get, ["sessions", "{name}"], personal(read_session)),
    Route(
      Post,
      ["sessions", "{name}", "turns", "{turn_id}", "stop"],
      personal(stop_turn),
    ),
    Route(
      Post,
      ["teams", "{team}", "sessions", "{name}", "messages"],
      of_team(send_message),
    ),
    Route(Get, ["teams", "{team}", "sessions", "{name}"], of_team(read_session)),
    Route(
      Post,
      ["teams", "{team}", "sessions", "{name}", "turns", "{turn_id}", "stop"],
      of_team(stop_turn),
    ),
    Route(
      Post,
      [
        "teams", "{team}", "sessions", "{name}", "turns", "{turn_id}",
        "approvals", "{id}",
      ],
      of_team(answer_card),
    ),
    Route(Get, ["board"], Answer(read_board)),
    Route(Get, ["skills"], Answer(skills_api.index)),
    Route(Get, ["skills", "{name}"], Answer(skills_api.read)),
    Route(Get, ["skills", "{name}", "history"], Answer(skills_api.history)),
    Route(Put, ["skills", "{name}", "in-use"], Answer(skills_api.put_in_use)),
    Route(Get, ["skills", "{name}", "access"], Answer(skill_access_api.list)),
    Route(Put, ["skills", "{name}", "access"], Answer(skill_access_api.change)),
    Route(Get, ["skill-proposals"], Answer(skill_proposals_api.index)),
    Route(Get, ["skill-proposals", "{id}"], Answer(skill_proposals_api.read)),
    Route(Put, ["skill-proposals", "{id}"], Answer(skill_proposals_api.propose)),
    Route(
      Post,
      ["skill-proposals", "{id}", "decision"],
      Answer(skill_proposals_api.decide),
    ),
    Route(
      Get,
      ["skills", "{name}", "versions", "{version}"],
      Answer(skills_api.version),
    ),
    Route(
      Put,
      ["skills", "{name}", "versions", "{version}"],
      Answer(skills_api.save),
    ),
    Route(
      Post,
      ["skills", "{name}", "versions", "{version}", "steps"],
      Answer(skills_api.step),
    ),
    Route(
      Post,
      ["sessions", "{name}", "turns", "{turn_id}", "approvals", "{id}"],
      personal(answer_card),
    ),
    Route(Get, ["turns", "{turn_id}", "events"], Stream(read_events)),
  ])
}

/// The files of a conversation, with either agent.
fn file_routes() -> List(Route) {
  use #(method, path, serve) <- list.flat_map([
    #(Post, ["files"], upload_file),
    #(Get, ["files"], of_session(file_api.index)),
    #(Get, ["files", "{id}"], of_session(file_api.download)),
    #(Delete, ["files", "{id}"], of_session(file_api.remove)),
  ])
  let path = ["sessions", "{name}", ..path]
  [
    Route(method, path, personal(serve)),
    Route(method, ["teams", "{team}", ..path], of_team(serve)),
  ]
}

/// Whose agent a conversation is with.
type Agent {
  Personal
  Team(name: String)
}

/// A route of a conversation, the same for both agents. `values` start with the
/// name of the conversation.
type Conversation =
  fn(Request, Context, Person, Agent, List(String)) -> Response

fn personal(serve: Conversation) -> Run {
  Answer(fn(request, context, person, values) {
    serve(request, context, person, Personal, values)
  })
}

fn of_team(serve: Conversation) -> Run {
  Answer(fn(request, context, person, values) {
    case values {
      [team, ..values] -> serve(request, context, person, Team(team), values)
      [] -> wisp.not_found()
    }
  })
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

fn stream(
  segments: List(String),
) -> Result(
  #(
    fn(HttpRequest(mist.Connection), Context, List(String)) ->
      HttpResponse(mist.ResponseData),
    List(String),
  ),
  Nil,
) {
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
  agent: Agent,
  values: List(String),
) -> Response {
  use name <- only(values)
  use session_id, sandbox_name <- opened(context, person, agent, name)
  session_api.accept_message(request, context, session_id, sandbox_name)
}

/// A file may come before the first message.
fn upload_file(
  request: Request,
  context: Context,
  person: Person,
  agent: Agent,
  values: List(String),
) -> Response {
  use name <- only(values)
  use session_id, _ <- opened(context, person, agent, name)
  file_api.upload(request, context, person, session_id)
}

/// The conversation, a new one if there was none, and the name of its sandbox.
/// A turn of a team gets a sandbox of its own, so without sandboxes nothing is
/// stored for it.
fn opened(
  context: Context,
  person: Person,
  agent: Agent,
  name: String,
  next: fn(String, String) -> Response,
) -> Response {
  case agent {
    Personal ->
      access.open_conversation(context, person, name, next(_, person.id))
    Team(team) -> {
      use <- access.require_member(context, person, team)
      case access.sandbox(context) {
        None -> reply.problem("no_sandbox", 409)
        Some(_) -> {
          let next = next(_, sessions.per_turn_sandbox)
          access.open_team_conversation(context, person, team, name, next)
        }
      }
    }
  }
}

fn only(values: List(String), next: fn(String) -> Response) -> Response {
  case values {
    [value] -> next(value)
    _ -> wisp.not_found()
  }
}

/// The conversation that is there already.
fn found(
  context: Context,
  person: Person,
  agent: Agent,
  name: String,
  next: fn(String) -> Response,
) -> Response {
  case agent {
    Personal -> access.require_conversation(context, person, name, next)
    Team(team) ->
      access.require_team_conversation(context, person, team, name, next)
  }
}

/// `serve` gets the session and the rest of the values.
fn of_session(
  serve: fn(Context, Person, String, List(String)) -> Response,
) -> Conversation {
  fn(_request, context, person, agent, values) {
    case values {
      [name, ..rest] -> {
        use session_id <- found(context, person, agent, name)
        serve(context, person, session_id, rest)
      }
      [] -> wisp.not_found()
    }
  }
}

fn read_session(
  _request: Request,
  context: Context,
  person: Person,
  agent: Agent,
  values: List(String),
) -> Response {
  case values {
    [name] -> {
      use session_id <- found(context, person, agent, name)
      session_api.read_session(context, session_id, name)
    }
    _ -> wisp.not_found()
  }
}

fn stop_turn(
  _request: Request,
  context: Context,
  person: Person,
  agent: Agent,
  values: List(String),
) -> Response {
  case values {
    [name, turn_id] -> {
      use session_id <- found(context, person, agent, name)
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
  agent: Agent,
  values: List(String),
) -> Response {
  case values {
    [name, turn_id, id] -> {
      use session_id <- found(context, person, agent, name)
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
