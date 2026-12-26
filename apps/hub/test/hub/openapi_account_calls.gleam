//// The calls of the operations on team roles, the link to Mattermost and the
//// permission to work while away: success and each error.

import gleam/http.{type Method, Delete, Get, Post, Put}
import gleam/http/request
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/api_session_support.{type Browser}
import hub/company_people
import hub/context.{type Context, Context, Mattermost}
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls
import hub/support
import instructions
import mattermost
import people
import wisp.{type Request}
import wisp/simulate

pub fn account_operation(of: Operation) -> Nil {
  use db <- support.with_database
  use admin <- company_people.with_administrator(db)
  let context = support.hub(db, None)
  case of.method, of.path {
    Get, "/api/v1/teams" -> index(of, context)
    Post, "/api/v1/teams" -> create(of, context, admin)
    Get, "/api/v1/teams/{team}/members" -> members(of, context, admin)
    Put, "/api/v1/teams/{team}/members/{person_id}" ->
      put_member(of, context, admin)
    Post, "/api/v1/mattermost/code" -> mattermost(of, context, 200)
    Delete, "/api/v1/mattermost" -> mattermost(of, context, 204)
    Get, "/api/v1/mattermost" -> not_sent(of, context)
    Get, "/api/v1/background" | Put, "/api/v1/background" ->
      background(of, context)
    Get, "/api/v1/instructions" | Put, "/api/v1/instructions" ->
      instructions(of, context)
    _, path -> panic as { "no calls test for " <> path }
  }
}

pub fn spend_operation(of: Operation) -> Nil {
  use db <- support.with_database
  use admin <- company_people.with_administrator(db)
  let context = support.hub(db, None)
  let team = company_people.team_of(db, admin, people.local_user.id)
  case of.path {
    "/api/v1/spend" -> read(of, context, call(Get, "spend"))
    "/api/v1/limits" -> read(of, context, call(Get, "limits"))
    "/api/v1/spend/report" -> report(of, context, admin)
    _ -> put_limit(of, context, admin, team)
  }
}

/// A reading that nothing but the token and the database can refuse.
fn read(of: Operation, context: Context, request: Request) -> Nil {
  openapi_calls.covered(of, [
    ask(context, of, 200, request),
    ask(context, of, 401, openapi_calls.without_token(request)),
    ..broken_database(context, of, request)
  ])
}

fn report(of: Operation, context: Context, admin: String) -> Nil {
  let own = call(Get, "spend/report")
  let asked = fn(scope) { request.set_query(own, [#("scope", scope)]) }
  let common = [
    ask(context, of, 200, own),
    ask(context, of, 401, openapi_calls.without_token(own)),
    ask(context, of, 403, asked("company")),
    ask(context, of, 404, asked("team/no-such")),
    ask(context, of, 422, asked("everybody")),
    ..broken_database(context, of, own)
  ]
  company_people.local_administrator(context.db, admin, fn() {
    openapi_calls.covered(of, [
      ask(context, of, 200, asked("company")),
      ..common
    ])
  })
}

fn put_limit(
  of: Operation,
  context: Context,
  admin: String,
  team: String,
) -> Nil {
  let to = fn(path) { call(Put, "limits/" <> path) }
  let limit = fn(path, micro) { to(path) |> with([#("limit_micro", micro)]) }
  let stored = limit("team/" <> team, json.null())
  let text = fn(text) { openapi_calls.raw(to("team/" <> team), text) }
  let common = [
    ask(context, of, 401, openapi_calls.without_token(stored)),
    ask(context, of, 403, stored),
    ask(context, of, 400, text("{")),
    ask(context, of, 415, to("team/" <> team)),
    ask(context, of, 413, text(string.repeat(" ", 200_001))),
    ..broken_database(context, of, stored)
  ]
  company_people.local_administrator(context.db, admin, fn() {
    openapi_calls.covered(of, [
      ask(context, of, 204, stored),
      ask(context, of, 404, limit("team/no-such-team", json.null())),
      ask(context, of, 404, limit("person/nobody", json.int(1))),
      ask(context, of, 422, limit("team/" <> team, json.int(-1))),
      ..common
    ])
  })
}

fn call(method: Method, path: String) -> Request {
  simulate.request(method, "/api/v1/" <> path)
  |> simulate.header("authorization", "Bearer " <> support.access_token)
}

fn with(request: Request, fields: List(#(String, Json))) -> Request {
  simulate.json_body(request, json.object(fields))
}

fn ask(
  context: Context,
  of: Operation,
  status: Int,
  request: Request,
) -> #(Int, String) {
  openapi_calls.expect(context, of, status, request)
}

/// The answers to a request that meets no database and one without its tables.
fn broken_database(
  context: Context,
  of: Operation,
  request: Request,
) -> List(#(Int, String)) {
  use away <- broken.database_away(context)
  let unavailable = ask(away, of, 503, request)
  use defect <- broken.database_defect(context)
  [unavailable, ask(defect, of, 500, request)]
}

fn index(of: Operation, context: Context) -> Nil {
  let request = call(Get, "teams")
  openapi_calls.covered(of, [
    ask(context, of, 200, request),
    ask(context, of, 401, openapi_calls.without_token(request)),
    ..broken_database(context, of, request)
  ])
}

/// What a request with a body can be refused for, whatever it asks.
fn bodies(
  context: Context,
  of: Operation,
  request: Request,
) -> List(#(Int, String)) {
  [
    ask(context, of, 400, openapi_calls.raw(request, "{")),
    ask(
      context,
      of,
      413,
      openapi_calls.raw(request, "{\"a\":\"" <> long() <> "\"}"),
    ),
    ask(context, of, 415, simulate.string_body(request, "x")),
    ask(context, of, 401, openapi_calls.without_token(request)),
    ask(
      context,
      of,
      403,
      api_session_support.without_form_key(context, request),
    ),
  ]
}

fn long() -> String {
  string.repeat("a", 200_000)
}

fn create(of: Operation, context: Context, admin: String) -> Nil {
  let named = fn(name) {
    call(Post, "teams") |> with([#("team", json.string(name))])
  }
  let request = named(support.fresh("t"))
  // A team with no member can be created again, one with a member cannot.
  let taken = company_people.team_of(context.db, admin, people.local_user.id)
  // The local user is no administrator of this installation.
  let hidden = ask(context, of, 404, request)
  let refused = bodies(context, of, request)
  let broken = broken_database(context, of, request)
  use <- company_people.local_administrator(context.db, admin)
  let made = support.fresh("t")
  openapi_calls.covered(of, [
    hidden,
    ask(context, of, 201, named(made)),
    ask(context, of, 409, named(taken)),
    ask(context, of, 422, named("Not A Team")),
    ..list.append(refused, broken)
  ])
}

fn members(of: Operation, context: Context, admin: String) -> Nil {
  let team = company_people.team_of(context.db, admin, people.local_user.id)
  let path = fn(name) { call(Get, "teams/" <> name <> "/members") }
  let request = path(team)
  // A plain member manages nothing.
  let hidden = ask(context, of, 404, request)
  let refused = ask(context, of, 401, openapi_calls.without_token(request))
  let broken = broken_database(context, of, request)
  company_people.lead(context.db, admin, team, people.local_user.id)
  openapi_calls.covered(of, [
    hidden,
    refused,
    ask(context, of, 200, request),
    ..broken
  ])
}

fn put_member(of: Operation, context: Context, admin: String) -> Nil {
  let team = company_people.team_of(context.db, admin, people.local_user.id)
  let other = company_people.someone(context.db, "Colleague").id
  let put = fn(member, role, seen) {
    call(Put, "teams/" <> team <> "/members/" <> member)
    |> with([#("role", role), #("seen", json.int(seen))])
  }
  let request = put(other, json.string("member"), 0)
  let hidden = ask(context, of, 404, request)
  let refused = bodies(context, of, request)
  let broken = broken_database(context, of, request)
  company_people.lead(context.db, admin, team, people.local_user.id)
  openapi_calls.covered(of, [
    hidden,
    ask(context, of, 204, request),
    ask(context, of, 409, put(other, json.string("lead"), 0)),
    ask(context, of, 422, put("nobody", json.string("member"), 0)),
    ..list.append(refused, broken)
  ])
}

fn mattermost(of: Operation, context: Context, done: Int) -> Nil {
  let api = mattermost.http("https://chat.example", "token")
  let configured = fn(context: Context) {
    let store = mattermost.postgres(context.db)
    Context(..context, mattermost: Some(Mattermost(store, api)))
  }
  let request = case of.method {
    Post -> call(Post, "mattermost/code")
    _ -> call(Delete, "mattermost")
  }
  let browser = api_session_support.sign_in(context)
  let from_browser = with_session(request, browser)
  use away <- broken.database_away(context)
  let unavailable = ask(configured(away), of, 503, request)
  use defect <- broken.database_defect(context)
  openapi_calls.covered(of, [
    unavailable,
    ask(configured(defect), of, 500, from_browser),
    ask(configured(context), of, done, request),
    ask(context, of, 404, request),
    ask(configured(context), of, 401, openapi_calls.without_token(request)),
    ask(
      configured(context),
      of,
      403,
      api_session_support.without_form_key(context, request),
    ),
  ])
}

/// Reading it changes nothing, so it needs no form key.
fn not_sent(of: Operation, context: Context) -> Nil {
  let api = mattermost.http("https://chat.example", "token")
  let configured = fn(context: Context) {
    let store = mattermost.postgres(context.db)
    Context(..context, mattermost: Some(Mattermost(store, api)))
  }
  let request = call(Get, "mattermost")
  let browser = api_session_support.sign_in(context)
  let from_browser = with_session(request, browser)
  use away <- broken.database_away(context)
  let unavailable = ask(configured(away), of, 503, request)
  use defect <- broken.database_defect(context)
  openapi_calls.covered(of, [
    unavailable,
    ask(configured(defect), of, 500, from_browser),
    ask(configured(context), of, 200, request),
    ask(context, of, 404, request),
    ask(configured(context), of, 401, openapi_calls.without_token(request)),
  ])
}

fn with_session(request: Request, browser: Browser) -> Request {
  api_session_support.with_cookie(request, browser.cookie)
  |> api_session_support.with_key(browser.form_key)
}

fn background(of: Operation, context: Context) -> Nil {
  let #(company, browser, _) = api_session_support.company(context, "Ada")
  let request = case of.method {
    Get -> call(Get, "background")
    _ -> call(Put, "background") |> with([#("allowed", json.bool(False))])
  }
  let own = with_session(request, browser)
  let shared = [
    ask(company, of, 401, openapi_calls.without_token(request)),
    // The local user has no company sign-in.
    ask(company, of, 404, request),
  ]
  let done = case of.method {
    Get -> [ask(company, of, 200, own)]
    _ -> [
      ask(company, of, 204, own),
      ask(company, of, 400, openapi_calls.raw(own, "{")),
      ask(
        company,
        of,
        413,
        openapi_calls.raw(own, "{\"a\":\"" <> long() <> "\"}"),
      ),
      ask(company, of, 415, simulate.string_body(own, "x")),
      ask(company, of, 422, with(own, [])),
      ask(
        company,
        of,
        403,
        api_session_support.with_cookie(request, browser.cookie),
      ),
    ]
  }
  let broken = broken_database(company, of, own)
  openapi_calls.covered(of, list.flatten([shared, done, broken]))
}

fn instructions(of: Operation, context: Context) -> Nil {
  case of.method {
    Get -> read_instructions(of, context)
    _ -> write_instructions(of, context)
  }
}

fn read_instructions(of: Operation, context: Context) -> Nil {
  let request = call(Get, "instructions")
  openapi_calls.covered(of, [
    ask(context, of, 200, request),
    ask(context, of, 401, openapi_calls.without_token(request)),
    ..broken_database(context, of, request)
  ])
}

/// The local user keeps their instructions, so each run writes its own text.
fn write_instructions(of: Operation, context: Context) -> Nil {
  let written = fn(text, seen) {
    call(Put, "instructions")
    |> with([#("text", json.string(text)), #("seen", json.int(seen))])
  }
  let request = written(support.fresh("Answer briefly. "), seen_now(context))
  openapi_calls.covered(of, [
    ask(context, of, 204, request),
    ask(context, of, 409, written("Another text.", 0)),
    ask(context, of, 422, written(string.repeat("a", 4001), 0)),
    ask(context, of, 422, written("a\u{0000}b", 0)),
    ..list.append(
      bodies(context, of, request),
      broken_database(context, of, request),
    )
  ])
}

fn seen_now(context: Context) -> Int {
  let assert Ok(versions) =
    instructions.recent(context.db, person: people.local_user.id)
  case versions {
    [current, ..] -> current.number
    [] -> 0
  }
}
