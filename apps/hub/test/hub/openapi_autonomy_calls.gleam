//// The calls of the operations on a person's autonomy: success and each error.

import gleam/http.{Delete, Get, Post, Put}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/api_session_support.{type Browser}
import hub/autonomy
import hub/company_people
import hub/context.{type Context, Context}
import hub/key_support
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls
import hub/support
import rights
import task_assignments
import task_priority
import tasks
import wisp.{type Request}
import wisp/simulate

pub fn autonomy_operation(of: Operation) -> Nil {
  use database <- support.with_database
  let #(context, ada, id) =
    api_session_support.company(support.hub(database, None), "Ada")
  // The tests of this hub ask the most, so nothing would be left to choose.
  let context = Context(..context, autonomy: autonomy.Full)
  let name = support.fresh("s")
  let message =
    api_session_support.message(ada, name, "Hello")
    |> api_session_support.with_key(ada.form_key)
  let assert #(202, _) = support.send(context, message)
  let session = "/api/v1/sessions/" <> name <> "/autonomy"
  let try = fn(context, status, request) {
    openapi_calls.expect(context, of, status, request)
  }
  case of.method, of.path {
    Get, "/api/v1/autonomy" -> {
      let request = api_session_support.ask(ada, Get, of.path)
      openapi_calls.covered(of, common(context, of, request, 200))
    }
    Get, "/api/v1/autonomy/delegation" -> {
      let request = api_session_support.ask(ada, Get, of.path)
      openapi_calls.covered(of, common(context, of, request, 200))
    }
    Put, "/api/v1/autonomy/delegation" -> {
      let request = body(ada, of, of.path, [#("max_depth", json.int(2))])
      let wrong = body(ada, of, of.path, [#("max_depth", json.int(9))])
      openapi_calls.covered(of, [
        try(context, 422, wrong),
        try(context, 403, without_key(ada, of, of.path)),
        ..list.append(
          bodies(context, of, request),
          common(context, of, request, 204),
        )
      ])
    }
    Get, "/api/v1/autonomy/waiting" -> {
      let request = api_session_support.ask(ada, Get, of.path)
      openapi_calls.covered(of, common(context, of, request, 200))
    }
    Post, "/api/v1/autonomy/waiting" -> {
      let request = changing(ada, of, of.path)
      openapi_calls.covered(of, [
        try(context, 403, without_key(ada, of, of.path)),
        ..common(context, of, request, 200)
      ])
    }
    Delete, "/api/v1/autonomy/changes" -> {
      let request = changing(ada, of, of.path)
      openapi_calls.covered(of, [
        try(context, 403, without_key(ada, of, of.path)),
        ..common(context, of, request, 204)
      ])
    }
    Put, "/api/v1/autonomy/mode" -> {
      let request = body(ada, of, of.path, [#("mode", json.string("full"))])
      let wrong = body(ada, of, of.path, [#("mode", json.string("ask"))])
      openapi_calls.covered(of, [
        try(context, 422, wrong),
        ..list.append(
          bodies(context, of, request),
          common(context, of, request, 204),
        )
      ])
    }
    Put, "/api/v1/autonomy/aspects/{id}" -> {
      let path = "/api/v1/autonomy/aspects/final"
      let value = [#("value", json.string("agent"))]
      let request = body(ada, of, path, value)
      let company = Context(..context, autonomy: autonomy.Reversible)
      openapi_calls.covered(of, [
        try(company, 409, request),
        try(context, 404, body(ada, of, "/api/v1/autonomy/aspects/x", value)),
        try(context, 422, body(ada, of, path, [])),
        ..list.append(
          bodies(context, of, request),
          common(context, of, request, 204),
        )
      ])
    }
    Put, "/api/v1/autonomy/tools" -> {
      let rule = fn(tool) {
        body(ada, of, of.path, [
          #("tool", json.string(tool)),
          #("value", json.string("ask")),
        ])
      }
      let request = rule("a/b")
      list.repeat(Nil, 100)
      |> list.index_map(fn(_, index) {
        let full = rule("full/" <> string.repeat("x", index + 1))
        try(context, 204, full)
      })
      openapi_calls.covered(of, [
        try(context, 409, request),
        try(context, 422, rule("no-slash")),
        try(context, 204, rule("full/x")),
        ..list.append(
          bodies(context, of, request),
          refusals(context, of, request),
        )
      ])
    }
    Get, "/api/v1/sessions/{name}/autonomy" -> {
      let request = api_session_support.ask(ada, Get, session)
      let path = fn(name) {
        api_session_support.ask(
          ada,
          Get,
          "/api/v1/sessions/" <> name <> "/autonomy",
        )
      }
      openapi_calls.covered(of, [
        try(context, 404, path(support.fresh("s"))),
        try(context, 422, path("a.b")),
        ..common(context, of, request, 200)
      ])
    }
    Put, "/api/v1/sessions/{name}/autonomy" -> {
      let mode = [#("mode", json.string("ask"))]
      let request = body(ada, of, session, mode)
      let at = fn(name) {
        body(ada, of, "/api/v1/sessions/" <> name <> "/autonomy", mode)
      }
      let key = key_support.key(context, id)
      let paid = support.fresh("paid")
      let assert #(202, _) = key_support.say(context, key, paid, paid)
      openapi_calls.covered(of, [
        try(context, 409, at(key_support.full(key, paid))),
        try(context, 404, at(support.fresh("s"))),
        try(context, 422, body(ada, of, session, [#("mode", json.string("x"))])),
        ..list.append(
          bodies(context, of, request),
          common(context, of, request, 204),
        )
      ])
    }
    _, path -> panic as { "no calls test for " <> path }
  }
}

/// The operations on the limits of a team and of a card.
pub fn limit_operation(of: Operation) -> Nil {
  use database <- support.with_database
  let #(context, ada, id) =
    api_session_support.company(support.hub(database, None), "Ada")
  let #(_, bo, bo_id) = api_session_support.company(context, "Bo")
  use admin <- company_people.with_administrator(database)
  let team = company_people.team_of(database, admin, id)
  company_people.lead(database, admin, team, id)
  let assert Ok(_) =
    rights.change_role(
      rights.postgres(database),
      scope: "team/" <> team,
      member: bo_id,
      role: Some(rights.Member),
      seen: 0,
      person: admin,
    )
  let card = fn(board) {
    let task = support.fresh("task")
    let assert Ok(_) =
      tasks.create_card(
        tasks.postgres(database),
        board,
        task,
        "Limited",
        "Body",
        task_assignments.no_review,
        [],
        Some("agent"),
        None,
        None,
        task_priority.normal,
      )
    task
  }
  let level = [#("level", json.string("reversible"))]
  let wrong = [#("level", json.string("full"))]
  let at = fn(team, rest) { "/api/v1/teams/" <> team <> rest }
  let put = fn(path, unknown, more) {
    let request = body(ada, of, path, level)
    let try = fn(status, request) {
      openapi_calls.expect(context, of, status, request)
    }
    openapi_calls.covered(of, [
      try(422, body(ada, of, path, wrong)),
      try(404, body(ada, of, unknown, level)),
      ..list.flatten([
        list.map(more, fn(one: #(Int, Request)) { try(one.0, one.1) }),
        bodies(context, of, request),
        common(context, of, request, 204),
      ])
    ])
  }
  case of.method, of.path {
    Get, _ -> {
      let request = api_session_support.ask(ada, Get, at(team, "/autonomy"))
      let unknown =
        api_session_support.ask(ada, Get, at("missing", "/autonomy"))
      let nobody = simulate.header(request, "cookie", "nobody=1")
      use away <- broken.database_away(context)
      let unavailable = openapi_calls.expect(away, of, 503, request)
      use defect <- broken.database_defect(context)
      openapi_calls.covered(of, [
        unavailable,
        openapi_calls.expect(defect, of, 500, request),
        openapi_calls.expect(context, of, 200, request),
        openapi_calls.expect(context, of, 404, unknown),
        openapi_calls.expect(context, of, 401, nobody),
      ])
    }
    _, "/api/v1/teams/{team}/autonomy" -> {
      let path = at(team, "/autonomy")
      put(path, at("missing", "/autonomy"), [#(403, body(bo, of, path, level))])
    }
    _, "/api/v1/teams/{team}/autonomy/critical" -> {
      let ask = [#("ask", json.bool(False))]
      let path = at(team, "/autonomy/critical")
      let request = body(ada, of, path, ask)
      let away = body(ada, of, at("missing", "/autonomy/critical"), ask)
      let try = fn(status, request) {
        openapi_calls.expect(context, of, status, request)
      }
      openapi_calls.covered(of, [
        try(422, body(ada, of, path, [#("ask", json.string("no"))])),
        try(403, without_key(ada, of, path)),
        try(403, body(bo, of, path, ask)),
        try(404, away),
        ..list.append(
          bodies(context, of, request),
          common(context, of, request, 204),
        )
      ])
    }
    _, "/api/v1/board/{task}/autonomy" -> {
      let task = card("person/" <> id)
      let path = "/api/v1/board/" <> task <> "/autonomy"
      put(path, "/api/v1/board/missing/autonomy", [])
    }
    _, _ -> {
      let task = card("team/" <> team)
      let path = at(team, "/board/" <> task <> "/autonomy")
      put(path, at("missing", "/board/" <> task <> "/autonomy"), [
        #(404, body(ada, of, at(team, "/board/missing/autonomy"), level)),
      ])
    }
  }
}

fn changing(browser: Browser, of: Operation, path: String) -> Request {
  api_session_support.ask(browser, of.method, path)
  |> api_session_support.with_key(browser.form_key)
}

fn without_key(browser: Browser, of: Operation, path: String) -> Request {
  api_session_support.ask(browser, of.method, path)
}

fn body(
  browser: Browser,
  of: Operation,
  path: String,
  fields: List(#(String, Json)),
) -> Request {
  changing(browser, of, path) |> simulate.json_body(json.object(fields))
}

/// What a body that cannot be read is answered.
fn bodies(
  context: Context,
  of: Operation,
  request: Request,
) -> List(#(Int, String)) {
  let try = fn(status, request) {
    openapi_calls.expect(context, of, status, request)
  }
  [
    try(400, openapi_calls.raw(request, "{")),
    try(
      413,
      simulate.json_body(request, json.string(string.repeat("a", 200_000))),
    ),
    try(415, simulate.string_body(request, "full")),
  ]
}

/// The token is not the browser, nobody is not let in, and a broken database.
fn refusals(
  context: Context,
  of: Operation,
  request: Request,
) -> List(#(Int, String)) {
  let try = fn(context, status, request) {
    openapi_calls.expect(context, of, status, request)
  }
  let token =
    simulate.header(request, "authorization", "Bearer " <> support.access_token)
  let nobody = simulate.header(request, "cookie", "nobody=1")
  use away <- broken.database_away(context)
  let unavailable = try(away, 503, request)
  use defect <- broken.database_defect(context)
  [
    unavailable,
    try(defect, 500, request),
    try(context, 403, token),
    try(context, 401, nobody),
  ]
}

fn common(
  context: Context,
  of: Operation,
  request: Request,
  done: Int,
) -> List(#(Int, String)) {
  [
    openapi_calls.expect(context, of, done, request),
    ..refusals(context, of, request)
  ]
}
