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
import mattermost_rooms as rooms
import people
import wisp.{type Request}
import wisp/simulate

pub fn account_operation(of: Operation) -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  let context = support.hub(database, None)
  case of.method, of.path {
    Get, "/api/v1/teams" -> index(of, context)
    Post, "/api/v1/teams" -> create(of, context, admin)
    Get, "/api/v1/teams/{team}/members" -> members(of, context, admin)
    Put, "/api/v1/teams/{team}/members/{person_id}" ->
      put_member(of, context, admin)
    Post, "/api/v1/mattermost/code" -> mattermost(of, context, 200)
    Delete, "/api/v1/mattermost" -> mattermost(of, context, 204)
    Get, "/api/v1/mattermost" -> not_sent(of, context)
    Get, "/api/v1/shared-chats"
    | Put, "/api/v1/shared-chats"
    | Put, "/api/v1/shared-chats/channels/{channel}"
    -> shared_chats(of, context, admin)
    Get, "/api/v1/background" | Put, "/api/v1/background" ->
      background(of, context)
    Get, "/api/v1/instructions" | Put, "/api/v1/instructions" ->
      instructions(of, context)
    _, path -> panic as { "no calls test for " <> path }
  }
}

pub fn spend_operation(of: Operation) -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  let context = support.hub(database, None)
  let team = company_people.team_of(database, admin, people.local_user.id)
  case of.path {
    "/api/v1/spend" -> read(of, context, call(Get, "spend"))
    "/api/v1/limits" -> read(of, context, call(Get, "limits"))
    "/api/v1/spend/report" -> report(of, context, admin)
    "/api/v1/spend/outcomes" -> outcomes(of, context, admin, team)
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
  company_people.local_administrator(context.database, admin, fn() {
    openapi_calls.covered(of, [
      ask(context, of, 200, asked("company")),
      ..common
    ])
  })
}

fn outcomes(
  of: Operation,
  context: Context,
  admin: String,
  team: String,
) -> Nil {
  let base = call(Get, "spend/outcomes")
  let request =
    request.set_query(base, [
      #("team", team),
      #("report", "2024-03"),
      #("baseline", "2023-12"),
    ])
  let common = [
    ask(context, of, 401, openapi_calls.without_token(request)),
    ask(context, of, 404, request),
    ask(context, of, 422, base),
    ..broken_database(context, of, request)
  ]
  company_people.local_administrator(context.database, admin, fn() {
    openapi_calls.covered(of, [ask(context, of, 200, request), ..common])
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
  company_people.local_administrator(context.database, admin, fn() {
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
  let taken =
    company_people.team_of(context.database, admin, people.local_user.id)
  // The local user is no administrator of this installation.
  let hidden = ask(context, of, 404, request)
  let refused = bodies(context, of, request)
  let broken = broken_database(context, of, request)
  use <- company_people.local_administrator(context.database, admin)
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
  let team =
    company_people.team_of(context.database, admin, people.local_user.id)
  let path = fn(name) { call(Get, "teams/" <> name <> "/members") }
  let request = path(team)
  // A plain member manages nothing.
  let hidden = ask(context, of, 404, request)
  let refused = ask(context, of, 401, openapi_calls.without_token(request))
  let broken = broken_database(context, of, request)
  company_people.lead(context.database, admin, team, people.local_user.id)
  openapi_calls.covered(of, [
    hidden,
    refused,
    ask(context, of, 200, request),
    ..broken
  ])
}

fn put_member(of: Operation, context: Context, admin: String) -> Nil {
  let team =
    company_people.team_of(context.database, admin, people.local_user.id)
  let other = company_people.someone(context.database, "Colleague").id
  let put = fn(member, role, seen) {
    call(Put, "teams/" <> team <> "/members/" <> member)
    |> with([#("role", role), #("seen", json.int(seen))])
  }
  let request = put(other, json.string("member"), 0)
  let hidden = ask(context, of, 404, request)
  let refused = bodies(context, of, request)
  let broken = broken_database(context, of, request)
  company_people.lead(context.database, admin, team, people.local_user.id)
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
    let store = mattermost.postgres(context.database, mattermost.on_mattermost)
    Context(..context, chats: [Mattermost(store, api)])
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

fn shared_chats(of: Operation, context: Context, admin: String) -> Nil {
  let configured = fn(context: Context) {
    Context(
      ..context,
      rooms: Some(rooms.mattermost("https://chat.example", "token")),
    )
  }
  let room = support.fresh("room")
  let assert Ok(Nil) =
    rooms.see(context.database, mattermost.on_mattermost, [
      rooms.Listed(room, "dev", False),
    ])
  let send = fn(method, path, body) {
    simulate.request(method, "/api/v1/" <> path)
    |> simulate.header("authorization", "Bearer " <> support.access_token)
    |> simulate.json_body(json.object(body))
  }
  let #(done, request, others) = case of.method, of.path {
    Get, _ -> #(200, call(Get, "shared-chats"), [])
    _, "/api/v1/shared-chats" -> {
      let good = send(Put, "shared-chats", [#("enabled", json.bool(True))])
      #(204, good, [
        #(422, send(Put, "shared-chats", [])),
        ..broken_bodies(good)
      ])
    }
    _, _ -> {
      let path = "shared-chats/channels/" <> room
      let good = send(Put, path, [#("allowed", json.bool(True))])
      #(204, good, [#(422, send(Put, path, [])), ..broken_bodies(good)])
    }
  }
  let browser = api_session_support.sign_in(context)
  let from_browser = with_session(request, browser)
  use away <- broken.database_away(context)
  let unavailable = ask(configured(away), of, 503, request)
  use defect <- broken.database_defect(context)
  let broken_answer = ask(configured(defect), of, 500, from_browser)
  // Before the appointment nobody who holds the token is an administrator.
  let denied = ask(configured(context), of, 403, request)
  use <- company_people.local_administrator(context.database, admin)
  let answers =
    list.map(others, fn(other) {
      ask(configured(context), of, other.0, other.1)
    })
  openapi_calls.covered(of, [
    unavailable,
    broken_answer,
    denied,
    ask(configured(context), of, done, request),
    ask(context, of, 404, request),
    ask(configured(context), of, 401, openapi_calls.without_token(request)),
    ..answers
  ])
}

fn broken_bodies(good: Request) -> List(#(Int, Request)) {
  [
    #(400, openapi_calls.raw(good, "{")),
    #(415, simulate.string_body(good, "Hello")),
    #(413, openapi_calls.raw(good, string.repeat(" ", 200_001))),
  ]
}

/// Reading it changes nothing, so it needs no form key.
fn not_sent(of: Operation, context: Context) -> Nil {
  let api = mattermost.http("https://chat.example", "token")
  let configured = fn(context: Context) {
    let store = mattermost.postgres(context.database, mattermost.on_mattermost)
    Context(..context, chats: [Mattermost(store, api)])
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
    instructions.recent(context.database, person: people.local_user.id)
  case versions {
    [current, ..] -> current.number
    [] -> 0
  }
}
