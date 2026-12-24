//// The public API. A route under `/api/v1` exists only as an entry of `routes`,
//// and `docs/openapi.json` describes each of them; a test compares the two.

import gleam/bytes_tree
import gleam/http.{type Method, Get, Post, Put}
import gleam/http/request.{type Request as HttpRequest} as http_request
import gleam/http/response.{type Response as HttpResponse}
import gleam/list
import gleam/result
import hub/context.{type Context}
import hub/conversation_api
import hub/sign_in
import hub/skill_access_api
import hub/skill_proposals_api
import hub/skills_api
import hub/tasks_api
import hub/team_board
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
    Route(
      Post,
      ["sessions", "{name}", "messages"],
      Answer(conversation_api.personal(conversation_api.send_message)),
    ),
    Route(
      Get,
      ["sessions", "{name}"],
      Answer(conversation_api.personal(conversation_api.read_session)),
    ),
    Route(
      Post,
      ["sessions", "{name}", "turns", "{turn_id}", "stop"],
      Answer(conversation_api.personal(conversation_api.stop_turn)),
    ),
    Route(
      Post,
      ["teams", "{team}", "sessions", "{name}", "messages"],
      Answer(conversation_api.of_team(conversation_api.send_message)),
    ),
    Route(
      Get,
      ["teams", "{team}", "sessions", "{name}"],
      Answer(conversation_api.of_team(conversation_api.read_session)),
    ),
    Route(
      Post,
      ["teams", "{team}", "sessions", "{name}", "turns", "{turn_id}", "stop"],
      Answer(conversation_api.of_team(conversation_api.stop_turn)),
    ),
    Route(
      Post,
      [
        "teams", "{team}", "sessions", "{name}", "turns", "{turn_id}",
        "approvals", "{id}",
      ],
      Answer(conversation_api.of_team(conversation_api.answer_card)),
    ),
    Route(Get, ["board"], Answer(read_board)),
    Route(Get, ["teams", "{team}", "board"], Answer(team_tasks)),
    Route(Post, ["teams", "{team}", "board"], Answer(add_team_task)),
    Route(Get, ["teams", "{team}", "board", "{task}"], Answer(team_task)),
    Route(
      Post,
      ["teams", "{team}", "board", "{task}", "actions"],
      Answer(change_team_task),
    ),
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
      Answer(conversation_api.personal(conversation_api.answer_card)),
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

fn read_board(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  tasks_api.board(context, person.id)
}

fn team_tasks(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [team] -> team_board.list(context, person, team)
    _ -> wisp.not_found()
  }
}

fn add_team_task(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [team] -> team_board.create(request, context, person, team)
    _ -> wisp.not_found()
  }
}

fn team_task(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [team, task] -> team_board.read(context, person, team, task)
    _ -> wisp.not_found()
  }
}

fn change_team_task(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [team, task] -> team_board.act(request, context, person, team, task)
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
