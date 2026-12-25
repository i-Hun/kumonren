//// The public API. A route under `/api/v1` exists only as an entry of `routes`,
//// and `docs/openapi.json` describes each of them; a test compares the two.

import gleam/bytes_tree
import gleam/http.{type Method, Delete, Get, Post, Put}
import gleam/http/request.{type Request as HttpRequest} as http_request
import gleam/http/response.{type Response as HttpResponse}
import gleam/list
import gleam/option.{type Option, None, Some}
import hub/account_api
import hub/agents_api
import hub/api_caller.{type Caller}
import hub/audit_api
import hub/browser_session_api
import hub/connect_accounts
import hub/connections_api
import hub/context.{type Context}
import hub/conversation_api
import hub/conversation_list_api
import hub/dictation_api
import hub/key_access
import hub/keys_api
import hub/memory_api
import hub/new_key_api
import hub/people_api
import hub/skill_access_api
import hub/skill_proposals_api
import hub/skills_api
import hub/spend_api
import hub/tasks_api
import hub/team_board
import hub/teams_api
import hub/triggers_api
import hub/turn_events
import hub/webhook/api as webhook_api
import mist
import people.{type Person}
import wisp.{type Request, type Response}

/// One route and who serves it.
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
  /// Wisp. `api_caller` lets the person in before `run`, and no program.
  Answer(run: fn(Request, Context, Person, List(String)) -> Response)
  /// The same, for an answer about the caller.
  AboutCaller(run: fn(Context, Caller) -> Response)
  /// For a person or a program with a key: `run` checks what the key opens.
  ForPrograms(run: fn(Request, Context, Caller, List(String)) -> Response)
  /// Wisp, for browser operations that check their own session requirements.
  WithoutSession(run: fn(Request, Context) -> Response)
  /// Mist, because Wisp cannot stream. `run` checks the caller and the method.
  Stream(
    run: fn(HttpRequest(mist.Connection), Context, List(String)) ->
      HttpResponse(mist.ResponseData),
  )
}

/// The whole public API.
pub fn routes() -> List(Route) {
  list.append(conversation_routes(), [
    Route(Get, ["sign-in"], WithoutSession(browser_session_api.ways)),
    Route(
      Post,
      ["browser-session"],
      WithoutSession(browser_session_api.sign_in),
    ),
    Route(
      Delete,
      ["browser-session"],
      WithoutSession(browser_session_api.sign_out),
    ),
    Route(Get, ["me"], AboutCaller(browser_session_api.me)),
    Route(Get, ["people"], Answer(people_api.index)),
    Route(Put, ["people", "{id}", "access"], Answer(people_api.decide)),
    Route(Get, ["sessions"], Answer(conversation_list_api.index)),
    Route(Get, ["agents"], Answer(agents_api.index)),
    Route(Get, ["audit"], Answer(audit_api.index)),
    Route(Get, ["triggers"], Answer(triggers_api.index)),
    Route(Post, ["triggers"], Answer(triggers_api.create)),
    Route(Delete, ["triggers", "{id}"], Answer(triggers_api.remove)),
    Route(Put, ["triggers", "{id}", "paused"], Answer(triggers_api.pause)),
    Route(Get, ["triggers", "{id}", "runs"], Answer(triggers_api.runs)),
    Route(Get, ["teams"], Answer(teams_api.index)),
    Route(Post, ["teams"], Answer(teams_api.create)),
    Route(Get, ["teams", "{team}", "members"], Answer(teams_api.members)),
    Route(
      Put,
      ["teams", "{team}", "members", "{person_id}"],
      Answer(teams_api.put_member),
    ),
    Route(Post, ["mattermost", "code"], Answer(account_api.link_code)),
    Route(Delete, ["mattermost"], Answer(account_api.unlink)),
    Route(Get, ["background"], Answer(account_api.background)),
    Route(Put, ["background"], Answer(account_api.put_background)),
    Route(Get, ["keys"], Answer(keys_api.index)),
    Route(Post, ["keys"], Answer(new_key_api.create)),
    Route(Post, ["teams", "{team}", "keys"], Answer(new_key_api.create_of_team)),
    Route(Put, ["keys", "{id}"], Answer(keys_api.change)),
    Route(Delete, ["keys", "{id}"], Answer(keys_api.revoke)),
    Route(Get, ["keys", "{id}", "notifications"], ForPrograms(webhook_api.read)),
    Route(Put, ["keys", "{id}", "notifications"], Answer(webhook_api.turn_on)),
    Route(
      Delete,
      ["keys", "{id}", "notifications"],
      Answer(webhook_api.turn_off),
    ),
    Route(Get, ["board"], Answer(tasks_api.board)),
    Route(Get, ["spend"], Answer(spend_api.mine)),
    Route(Post, ["dictation"], Answer(dictation_api.transcribe)),
    Route(Post, ["login", "accounts"], WithoutSession(connect_accounts.advance)),
    Route(Get, ["connections"], Answer(connections_api.index)),
    Route(Post, ["connections", "{server}"], Answer(connections_api.begin)),
    Route(Delete, ["connections", "{server}"], Answer(connections_api.forget)),
    Route(Get, ["teams", "{team}", "board"], Answer(team_tasks)),
    Route(Post, ["teams", "{team}", "board"], Answer(add_team_task)),
    Route(Get, ["teams", "{team}", "board", "{task}"], Answer(team_task)),
    Route(
      Post,
      ["teams", "{team}", "board", "{task}", "actions"],
      Answer(change_team_task),
    ),
    Route(Get, ["memories"], Answer(memory_api.index)),
    Route(Post, ["memories"], Answer(memory_api.add)),
    Route(Post, ["memories", "search"], Answer(memory_api.search)),
    Route(Put, ["memories", "{id}"], Answer(memory_api.correct)),
    Route(Delete, ["memories", "{id}"], Answer(memory_api.delete)),
    Route(Post, ["memories", "{id}", "share"], Answer(memory_api.share)),
    Route(Get, ["teams", "{team}", "memories"], Answer(memory_api.of_team)),
    Route(
      Put,
      ["teams", "{team}", "memories", "{id}"],
      Answer(memory_api.correct_of_team),
    ),
    Route(
      Delete,
      ["teams", "{team}", "memories", "{id}"],
      Answer(memory_api.delete_of_team),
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
    Route(Get, ["turns", "{turn_id}", "events"], Stream(read_events)),
  ])
}

/// Each operation of a conversation is there for either agent.
fn conversation_routes() -> List(Route) {
  list.append(list_change_routes(), key_checked_routes())
}

fn list_change_routes() -> List(Route) {
  use #(method, path, serve) <- list.flat_map(conversation_api.list_changes())
  let personal = fn(request, context, person, values) {
    serve(request, context, person, conversation_api.Personal, values)
  }
  let of_team = fn(request, context, person, values) {
    case values {
      [team, ..values] ->
        serve(request, context, person, conversation_api.Team(team), values)
      [] -> wisp.not_found()
    }
  }
  both_agents(method, path, Answer(personal), Answer(of_team))
}

fn key_checked_routes() -> List(Route) {
  use #(method, path, reach, serve) <- list.flat_map(
    conversation_api.operations(),
  )
  let personal = fn(request, context, caller, values) {
    let agent = conversation_api.Personal
    key_access.converse(request, context, caller, agent, reach, serve, values)
  }
  let of_team = fn(request, context, caller, values) {
    case values {
      [team, ..values] -> {
        let agent = conversation_api.Team(team)
        key_access.converse(
          request,
          context,
          caller,
          agent,
          reach,
          serve,
          values,
        )
      }
      [] -> wisp.not_found()
    }
  }
  both_agents(method, path, ForPrograms(personal), ForPrograms(of_team))
}

fn both_agents(
  method: Method,
  path: List(String),
  personal: Run,
  of_team: Run,
) -> List(Route) {
  let path = ["sessions", "{name}", ..path]
  [
    Route(method, path, personal),
    Route(method, ["teams", "{team}", ..path], of_team),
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
      Some(#(run, values)) -> run(request, context, values)
      None -> wisp_handler(request)
    }
  }
}

fn stream(
  segments: List(String),
) -> Option(
  #(
    fn(HttpRequest(mist.Connection), Context, List(String)) ->
      HttpResponse(mist.ResponseData),
    List(String),
  ),
) {
  case segments {
    ["api", "v1", ..path] ->
      list.find_map(routes(), fn(route) {
        case route.run {
          Stream(run) ->
            values(route.path, path)
            |> option.map(fn(values) { #(run, values) })
            |> option.to_result(Nil)
          Answer(_) | AboutCaller(_) | ForPrograms(_) | WithoutSession(_) ->
            Error(Nil)
        }
      })
      |> option.from_result
    _ -> None
  }
}

/// `path` is what follows `/api/v1`. No answer is for a cache.
pub fn handle(
  request: Request,
  context: Context,
  path: List(String),
) -> Response {
  let found =
    list.map(routes(), fn(route) {
      case route.run {
        Answer(_) | AboutCaller(_) | ForPrograms(_) | WithoutSession(_) ->
          values(route.path, path)
          |> option.map(fn(values) { #(route.method, route.run, values) })
        Stream(_) -> None
      }
    })
    |> option.values
  let asked = list.find(found, fn(match) { match.0 == request.method })
  case found, asked {
    [], _ -> wisp.not_found()
    _, Ok(#(_, run, values)) -> serve(run, request, context, values)
    _, Error(Nil) -> {
      use _ <- api_caller.require(request, context)
      wisp.method_not_allowed(list.map(found, fn(match) { match.0 }))
    }
  }
  |> response.set_header("cache-control", "no-store")
}

fn serve(
  run: Run,
  request: Request,
  context: Context,
  values: List(String),
) -> Response {
  case run {
    Answer(run) -> {
      use caller <- api_caller.require_person(request, context)
      run(request, context, api_caller.person(caller), values)
    }
    AboutCaller(run) ->
      api_caller.require_person(request, context, run(context, _))
    ForPrograms(run) -> {
      use caller <- api_caller.require(request, context)
      run(request, context, caller, values)
    }
    WithoutSession(run) -> run(request, context)
    Stream(_) -> wisp.not_found()
  }
}

/// What the path has in the places of the template, if it fits.
fn values(template: List(String), path: List(String)) -> Option(List(String)) {
  case template, path {
    [], [] -> Some([])
    ["{" <> _, ..template], [value, ..path] ->
      values(template, path) |> option.map(list.prepend(_, value))
    [expected, ..template], [given, ..path] if expected == given ->
      values(template, path)
    _, _ -> None
  }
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
