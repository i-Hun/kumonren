//// The calls of the operations on the board of a team: success and each error.

import gleam/http.{Get, Post}
import gleam/http/request as http_request
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/api_session_support
import hub/context.{type Context}
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls as calls
import hub/support
import hub/team_board_support.{type World}
import rights
import wisp.{type Request}
import wisp/simulate

pub fn board_operation(of: Operation) -> Nil {
  use world <- team_board_support.with_world
  let root = "/api/v1/teams/" <> world.team <> "/board"
  case of.method, of.path {
    Get, "/api/v1/teams/{team}/board" -> read_board(of, world, root)
    Post, "/api/v1/teams/{team}/board" -> create(of, world, root)
    Get, "/api/v1/teams/{team}/board/{task}" -> read(of, world, root)
    Post, "/api/v1/teams/{team}/board/{task}/actions" -> act(of, world, root)
    _, path -> panic as { "no calls test for " <> path }
  }
}

fn add(key: String, root: String, title: String) -> Request {
  calls.post(root, key, [#("title", json.string(title))])
}

/// The id of a new task that is for nobody.
fn added(world: World, root: String) -> String {
  let request = add(support.fresh("k"), root, "Task")
  let assert #(200, body) = support.send(world.context, request)
  team_board_support.text(body, ["task", "id"])
}

/// The statuses that every operation of the board shares.
fn shared(
  of: Operation,
  world: World,
  request: Request,
) -> List(#(Int, String)) {
  let context = world.context
  let unavailable =
    calls.expect(
      broken.member_check_fails(context, rights.TryAgain),
      of,
      503,
      request,
    )
  use defect <- broken.boards_defect(context)
  [
    calls.expect(context, of, 401, calls.without_token(request)),
    calls.expect(
      context,
      of,
      404,
      http_request.Request(..request, path: in_no_team(request.path)),
    ),
    unavailable,
    calls.expect(defect, of, 500, request),
  ]
}

/// The same path in a team that is not there.
fn in_no_team(path: String) -> String {
  case string.split_once(path, "/board") {
    Ok(#(_, rest)) -> "/api/v1/teams/none/board" <> rest
    Error(Nil) -> path
  }
}

fn read_board(of: Operation, world: World, root: String) -> Nil {
  let _ = added(world, root)
  let shown = calls.expect(world.context, of, 200, calls.get(root))
  calls.covered(of, [shown, ..shared(of, world, calls.get(root))])
}

/// What every request with a body may be refused for.
fn bodies(
  of: Operation,
  context: Context,
  url: String,
  valid: Request,
) -> List(#(Int, String)) {
  let try = fn(status, request) { calls.expect(context, of, status, request) }
  let long = string.repeat("a", 200_000)
  [
    try(400, calls.raw(calls.post(url, "r", []), "{")),
    try(403, api_session_support.without_form_key(context, valid)),
    try(413, calls.post(url, "r", [#("title", json.string(long))])),
    try(415, simulate.string_body(valid, "Hello")),
    try(422, calls.post(url, "r", [])),
    try(422, calls.post(url, "a.b", [#("title", json.string("x"))])),
  ]
}

fn create(of: Operation, world: World, root: String) -> Nil {
  let context = world.context
  let request = add("create", root, "Plan")
  let try = fn(status, request) { calls.expect(context, of, status, request) }
  let answers = [
    try(200, request),
    try(200, request),
    try(409, add("create", root, "Other")),
    try(
      404,
      calls.post(root, "parent", [
        #("title", json.string("x")),
        #("waits_for", json.array(["none"], json.string)),
      ]),
    ),
  ]
  calls.covered(
    of,
    list.flatten([
      answers,
      bodies(of, context, root, request),
      shared(of, world, request),
    ]),
  )
}

fn read(of: Operation, world: World, root: String) -> Nil {
  let context = world.context
  let id = added(world, root)
  let url = root <> "/" <> id
  let try = fn(status, request) { calls.expect(context, of, status, request) }
  calls.covered(of, [
    try(200, calls.get(url)),
    try(404, calls.get(root <> "/none")),
    try(422, calls.get(root <> "/a%20b")),
    ..shared(of, world, calls.get(url))
  ])
}

fn act(of: Operation, world: World, root: String) -> Nil {
  let context = world.context
  let id = added(world, root)
  let url = root <> "/" <> id <> "/actions"
  let action = fn(name, fields) {
    calls.post(url, support.fresh("k"), [
      #("action", json.string(name)),
      ..fields
    ])
  }
  let at = [#("revision", json.int(0))]
  let request =
    action("assign", [
      #("assignee", json.string("agent")),
      #("assignment", json.int(0)),
    ])
  let try = fn(context, status, request) {
    calls.expect(context, of, status, request)
  }
  let without = context.Context(..context, sandbox: None)
  let answers = [
    try(context, 200, request),
    try(without, 409, action("start", at)),
    try(context, 403, action("finish", at)),
    try(context, 409, action("accept", at)),
    try(
      context,
      404,
      calls.post(root <> "/none/actions", "r", [
        #("action", json.string("cancel")),
      ]),
    ),
    try(context, 422, action("start", [])),
    try(context, 422, action("assign", [])),
    try(context, 422, action("jump", [])),
    try(context, 200, action("start", at)),
  ]
  calls.covered(
    of,
    list.flatten([
      answers,
      bodies(of, context, url, request),
      shared(of, world, request),
    ]),
  )
}
