//// Task boards and their threads: success and each error.

import gleam/http.{Get, Post}
import gleam/http/request as http_request
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/api_session_support
import hub/company_people
import hub/context.{type Context}
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls as calls
import hub/openapi_card_file_calls
import hub/support
import hub/team_board_support.{type World}
import people
import rights
import task_assignments
import tasks
import wisp.{type Request}
import wisp/simulate

pub fn board_operation(of: Operation) -> Nil {
  use world <- team_board_support.with_world
  let root = "/api/v1/teams/" <> world.team <> "/board"
  case of.method, of.path {
    Get, "/api/v1/teams/{team}/board" -> read_board(of, world, root)
    Post, "/api/v1/teams/{team}/board" -> create(of, world, root)
    Post, "/api/v1/teams/{team}/board/plan" -> plan(of, world, root <> "/plan")
    Get, "/api/v1/teams/{team}/board/checks" ->
      setting(of, world, root <> "/checks", True)
    Get, "/api/v1/board/checks" -> setting(of, world, of.path, False)
    _, "/api/v1/teams/{team}/board/model" ->
      setting(of, world, root <> "/model", True)
    _, "/api/v1/teams/{team}/model-purposes" ->
      setting(
        of,
        world,
        "/api/v1/teams/" <> world.team <> "/model-purposes",
        True,
      )
    _, "/api/v1/model-purposes" -> setting(of, world, of.path, False)
    Post, "/api/v1/board" -> personal_create(of, world)
    Post, "/api/v1/board/plans" -> plans(of, world, of.path, "ask")
    Post, "/api/v1/board/plans/{plan}" ->
      plans(of, world, "/api/v1/board/plans/none", "action")
    _, "/api/v1/board/model" -> setting(of, world, of.path, False)
    Get, "/api/v1/board/{task}/attempts" -> attempts(of, world)
    Get, "/api/v1/board/{task}" -> personal_read(of, world)
    Post, "/api/v1/board/{task}/actions" -> personal_act(of, world)
    Post, "/api/v1/board/{task}/order" -> order(of, world, "/api/v1/board")
    Get, "/api/v1/teams/{team}/board/{task}" -> read(of, world, root)
    Post, "/api/v1/teams/{team}/board/{task}/actions" -> act(of, world, root)
    Post, "/api/v1/teams/{team}/board/{task}/order" -> order(of, world, root)
    _, "/api/v1/teams/{team}/board/{task}/files" <> _
    | _, "/api/v1/teams/{team}/board/{task}/proposal"
    -> openapi_card_file_calls.card_calls(of, world, root, shared(of, world, _))
    _, "/api/v1/board/{task}/files" <> _ | _, "/api/v1/board/{task}/proposal" ->
      openapi_card_file_calls.card_calls(
        of,
        world,
        "/api/v1/board",
        personal_failures(of, world.context, _),
      )
    Post, "/api/v1/teams/{team}/board/{task}/" <> operation ->
      mutate(of, world, root, added(world, root), operation)
    Post, "/api/v1/board/{task}/" <> operation ->
      mutate(of, world, "/api/v1/board", personal(world), operation)
    Get, "/api/v1/board/{task}/comments" -> comments(of, world)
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
  let assert "/api/v1/teams/" <> team = path
  let assert Ok(#(_, rest)) = string.split_once(team, "/")
  "/api/v1/teams/none/" <> rest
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
      422,
      calls.post(root, "unavailable", [
        #("title", json.string("Plan")),
        #("model", json.string("not-offered")),
      ]),
    ),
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

fn personal_create(of: Operation, world: World) -> Nil {
  let context = world.context
  let root = "/api/v1/board"
  let key = support.fresh("create")
  let request =
    calls.post(root, key, [
      #("title", json.string("Private")),
      #("model", json.string(support.model)),
    ])
  let try = fn(status, request) { calls.expect(context, of, status, request) }
  calls.covered(
    of,
    list.flatten([
      [
        try(200, request),
        try(200, request),
        try(409, add(key, root, "Private")),
        try(
          404,
          calls.post(root, support.fresh("k"), [
            #("title", json.string("Wait")),
            #("waits_for", json.array(["missing"], json.string)),
          ]),
        ),
      ],
      bodies(of, context, root, request),
      personal_failures(of, context, request),
    ]),
  )
}

/// `field` is the one that the body of the request must hold.
fn plans(of: Operation, world: World, url: String, field: String) -> Nil {
  let context = world.context
  let value = case field {
    "ask" -> json.bool(True)
    _ -> json.string("start")
  }
  let request = calls.post(url, "plans", [#(field, value)])
  let try = fn(status, request) { calls.expect(context, of, status, request) }
  use away <- broken.database_away(context)
  use defect <- broken.database_defect(context)
  calls.covered(of, [
    try(200, request),
    try(400, calls.raw(calls.post(url, "r", []), "{")),
    try(401, calls.without_token(request)),
    try(403, api_session_support.without_form_key(context, request)),
    try(
      413,
      calls.post(url, "r", [#(field, json.string(string.repeat("a", 200_000)))]),
    ),
    try(415, simulate.string_body(request, "Hello")),
    try(422, calls.post(url, "r", [])),
    try(422, calls.post(url, "a.b", [#(field, value)])),
    calls.expect(away, of, 503, request),
    calls.expect(defect, of, 500, request),
  ])
}

fn plan(of: Operation, world: World, url: String) -> Nil {
  let context = world.context
  let put = fn(key, titles) {
    let card = fn(title) { json.object([#("title", json.string(title))]) }
    calls.post(url, key, [
      #("model", json.string(support.model)),
      #("cards", json.array(titles, card)),
    ])
  }
  let request = put("plan", ["Build", "Check"])
  let try = fn(status, request) { calls.expect(context, of, status, request) }
  let answers = [
    try(200, request),
    try(200, request),
    try(409, put("plan", ["Build"])),
    try(404, http_request.Request(..request, path: in_no_team(url))),
    try(422, put("empty", [])),
    try(422, put("large", list.repeat("Task", 51))),
  ]
  calls.covered(
    of,
    list.flatten([
      answers,
      bodies(of, context, url, request),
      failures(of, context, request),
    ]),
  )
}

fn setting(of: Operation, world: World, url: String, team: Bool) -> Nil {
  let context = world.context
  let key = support.fresh("setting")
  let fields = case string.ends_with(url, "/model-purposes") {
    True -> [#("purpose", json.string("compaction"))]
    False -> []
  }
  let put = fn(model) { calls.post(url, key, [#("model", model), ..fields]) }
  let request = case of.method {
    Get -> calls.get(url)
    _ -> put(json.null())
  }
  let try = fn(status, request) { calls.expect(context, of, status, request) }
  let missing = case team {
    True -> [try(404, http_request.Request(..request, path: in_no_team(url)))]
    False -> []
  }
  let answers = case of.method {
    Get -> [try(200, request)]
    _ -> {
      case team {
        True -> {
          try(403, request)
          company_people.lead(
            world.database,
            world.admin,
            world.team,
            people.local_user.id,
          )
        }
        False -> Nil
      }
      [
        try(200, request),
        try(200, request),
        try(409, put(json.string(support.model))),
        ..bodies(of, context, url, request)
      ]
    }
  }
  calls.covered(
    of,
    list.flatten([answers, missing, failures(of, context, request)]),
  )
}

fn read(of: Operation, world: World, root: String) -> Nil {
  let context = world.context
  let id = team_board_support.added(world, "History", people.local_user.id)
  let assert #(200, _) =
    team_board_support.act(world, id, "start", team_board_support.at(0))
  let url = root <> "/" <> id
  let assert #(200, _) =
    support.send(
      context,
      change(url <> "/comments", "comments", json.string("Question")),
    )
  let try = fn(status, request) { calls.expect(context, of, status, request) }
  calls.covered(of, [
    try(200, calls.get(url)),
    try(404, calls.get(root <> "/none")),
    try(422, calls.get(root <> "/a%20b")),
    ..shared(of, world, calls.get(url))
  ])
}

fn order(of: Operation, world: World, root: String) -> Nil {
  let context = world.context
  let id = added(world, root)
  let anchor = added(world, root)
  let url = root <> "/" <> id <> "/order"
  let move = fn(key, anchor, side) {
    calls.post(url, key, [
      #("column", json.string("todo")),
      #("anchor", json.string(anchor)),
      #("side", json.string(side)),
    ])
  }
  let key = support.fresh("move")
  let request = move(key, anchor, "before")
  let try = fn(status, request) { calls.expect(context, of, status, request) }
  let answers = [
    try(200, request),
    try(200, request),
    try(409, move(key, anchor, "after")),
    try(404, move("unknown", "none", "before")),
    try(422, move("invalid", anchor, "above")),
  ]
  calls.covered(
    of,
    list.flatten([
      answers,
      bodies(of, context, url, request),
      case root {
        "/api/v1/board" -> personal_failures(of, context, request)
        _ -> shared(of, world, request)
      },
    ]),
  )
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
  let confirmed = [#("model", json.string(context.model)), ..at]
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
    try(without, 409, action("start", confirmed)),
    try(context, 409, action("start", at)),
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
    try(context, 200, action("start", confirmed)),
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

fn personal(world: World) -> String {
  let task = support.fresh("task")
  let assert Ok(tasks.Applied) =
    tasks.create(
      world.context.tasks,
      board_id: "person/" <> people.local_user.id,
      task_id: task,
      title: "Private",
      body: "",
      acceptance: task_assignments.no_review,
      parents: [],
      assignee: None,
    )
  task
}

fn personal_read(of: Operation, world: World) -> Nil {
  let get = fn(id) { calls.get("/api/v1/board/" <> id) }
  let request = get(personal(world))
  calls.covered(of, [
    calls.expect(world.context, of, 200, request),
    calls.expect(world.context, of, 404, get("missing")),
    calls.expect(world.context, of, 422, get("a%20b")),
    ..personal_failures(of, world.context, request)
  ])
}

fn personal_act(of: Operation, world: World) -> Nil {
  let context = world.context
  let url = "/api/v1/board/" <> personal(world) <> "/actions"
  let act = fn(name, fields) {
    calls.post(url, support.fresh("k"), [
      #("action", json.string(name)),
      ..fields
    ])
  }
  let request =
    act("assign", [
      #("assignment", json.int(0)),
      #("assignee", json.string("agent")),
    ])
  let try = fn(status, req) { calls.expect(context, of, status, req) }
  let at = team_board_support.at(0)
  let answers = [
    try(403, act("start", at)),
    try(
      422,
      act("assign", [
        #("assignee", json.string(world.bo.id)),
        #("assignment", json.int(0)),
      ]),
    ),
    try(200, request),
    try(200, request),
    try(403, act("start", [#("model", json.string(context.model)), ..at])),
    try(409, act("accept", at)),
    try(422, act("schedule", [])),
    try(422, act("plan", at)),
    try(
      404,
      calls.post("/api/v1/board/missing/actions", "k", [
        #("action", json.string("cancel")),
      ]),
    ),
  ]
  calls.covered(
    of,
    list.flatten([
      answers,
      bodies(of, context, url, request),
      personal_failures(of, context, request),
    ]),
  )
}

fn attempts(of: Operation, world: World) -> Nil {
  let context = world.context
  let task = personal(world)
  let assert Ok(lease) =
    tasks.claim(
      context.tasks,
      board_id: "person/" <> people.local_user.id,
      task_id: task,
      worker_id: people.local_user.id,
      claim_key: support.fresh("k"),
      ttl_seconds: 60,
      assignee: None,
    )
  let assert Ok(_) =
    tasks.finish(
      context.tasks,
      board_id: "person/" <> people.local_user.id,
      task_id: task,
      claim_no: lease.claim_no,
      result: None,
    )
  let get = fn(id) { calls.get("/api/v1/board/" <> id <> "/attempts") }
  let request = get(task)
  let shown = calls.expect(context, of, 200, request)
  let assert openapi.Array([attempt]) =
    openapi.at(openapi.parse(shown.1), ["attempts"])
  assert openapi.at(attempt, ["revision"]) == openapi.Integer(lease.claim_no)
  calls.covered(of, [
    shown,
    calls.expect(context, of, 404, get("missing")),
    calls.expect(context, of, 422, get("a%20b")),
    ..personal_failures(of, context, request)
  ])
}

fn personal_failures(
  of: Operation,
  context: Context,
  request: Request,
) -> List(#(Int, String)) {
  use away <- broken.boards_away(context)
  use defect <- broken.boards_defect(context)
  [
    calls.expect(context, of, 401, calls.without_token(request)),
    calls.expect(away, of, 503, request),
    calls.expect(defect, of, 500, request),
  ]
}

fn change(url: String, operation: String, value: json.Json) -> Request {
  let fields = case operation {
    "comments" -> [
      #("action", json.string("add")),
      #("text", value),
    ]
    "edit" -> [#("title", json.string("Name")), #("body", value)]
    "model" -> [#("model", value), #("revision", json.int(0))]
    _ -> panic as operation
  }
  calls.post(url, "first", fields)
}

fn mutate(
  of: Operation,
  world: World,
  root: String,
  id: String,
  operation: String,
) -> Nil {
  let url = root <> "/" <> id <> "/" <> operation
  let context = world.context
  let try = fn(status, request) { calls.expect(context, of, status, request) }
  let #(before, after) = case operation {
    "model" -> #(json.string(support.model), json.null())
    _ -> #(json.string("New"), json.string("Different"))
  }
  let request = change(url, operation, before)
  let applied = try(200, request)
  assert applied.1 == "{\"replayed\":false}"
  let repeated = try(200, request)
  assert repeated.1 == "{\"replayed\":true}"
  let absent = root <> "/missing/" <> operation
  let answers = [
    applied,
    repeated,
    try(409, change(url, operation, after)),
    try(404, change(absent, operation, before)),
    ..bodies(of, context, url, request)
  ]
  calls.covered(of, list.append(answers, failures(of, context, request)))
}

fn comments(of: Operation, world: World) -> Nil {
  let context = world.context
  let path = fn(id) { "/api/v1/board/" <> id <> "/comments" }
  let url = path(personal(world))
  let assert #(200, _) =
    support.send(context, change(url, "comments", json.string("New")))
  let request = calls.get(url)
  calls.covered(of, [
    calls.expect(context, of, 200, request),
    calls.expect(context, of, 404, calls.get(path("missing"))),
    calls.expect(context, of, 422, calls.get(path("a%20b"))),
    ..failures(of, context, request)
  ])
}

fn failures(
  of: Operation,
  context: Context,
  request: Request,
) -> List(#(Int, String)) {
  use away <- broken.database_away(context)
  use defect <- broken.database_defect(context)
  [
    calls.expect(context, of, 401, calls.without_token(request)),
    calls.expect(away, of, 503, request),
    calls.expect(defect, of, 500, request),
  ]
}
