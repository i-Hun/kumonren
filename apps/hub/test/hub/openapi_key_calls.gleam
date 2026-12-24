//// The calls of the operations on API keys: success and each error.

import gleam/http.{Delete, Get, Post}
import gleam/option.{None}
import gleam/string
import hub/api_session_support.{type Browser}
import hub/company_people
import hub/context.{type Context}
import hub/key_support
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls
import hub/support
import wisp.{type Request}
import wisp/simulate

pub fn key_operation(of: Operation) -> Nil {
  case of.method, of.path {
    Get, "/api/v1/keys" -> list_keys(of)
    Post, "/api/v1/keys" -> create(of)
    Delete, "/api/v1/keys/{id}" -> revoke(of)
    Post, "/api/v1/teams/{team}/keys" -> create_of_team(of)
    _, path -> panic as { "no calls test for " <> path }
  }
}

fn as_local(request: Request) -> Request {
  key_support.with(request, support.access_token)
}

fn list_keys(of: Operation) -> Nil {
  use db <- support.with_database
  let context = support.hub(db, None)
  let request = openapi_calls.get(of.path)
  let _ = key_support.of_local_user(context, "read")
  use away <- broken.database_away(context)
  let unavailable = openapi_calls.expect(away, of, 503, request)
  use defect <- broken.database_defect(context)
  openapi_calls.covered(of, [
    unavailable,
    openapi_calls.expect(defect, of, 500, request),
    openapi_calls.expect(context, of, 200, request),
    openapi_calls.expect(context, of, 401, openapi_calls.without_token(request)),
  ])
}

/// What every operation that makes a key answers. `path` takes the request of
/// the administrator or the local user.
fn made(
  context: Context,
  of: Operation,
  request: Request,
  signed: fn(Request) -> Request,
) -> List(#(Int, String)) {
  let try = fn(status, request) {
    openapi_calls.expect(context, of, status, request)
  }
  let body = fn(name, access, days) {
    signed(simulate.json_body(request, key_support.wanted(name, access, days)))
  }
  let good = body("ci", "write", 30)
  [
    try(201, good),
    try(400, openapi_calls.raw(good, "{")),
    try(401, openapi_calls.without_token(good)),
    try(413, body(string.repeat("a", 200_000), "read", 1)),
    try(415, simulate.string_body(good, "Hello")),
    try(422, body("ci", "everything", 1)),
    try(422, body("ci", "read", 366)),
    try(422, body(" ", "read", 1)),
  ]
}

fn create(of: Operation) -> Nil {
  use db <- support.with_database
  let context = support.hub(db, None)
  let browser = api_session_support.sign_in(context)
  let request = simulate.request(Post, of.path)
  let good =
    as_local(simulate.json_body(request, key_support.wanted("ci", "read", 1)))
  let unsigned =
    api_session_support.with_cookie(
      simulate.json_body(request, key_support.wanted("ci", "read", 1)),
      browser.cookie,
    )
  use away <- broken.database_away(context)
  let unavailable = openapi_calls.expect(away, of, 503, good)
  use defect <- broken.database_defect(context)
  openapi_calls.covered(of, [
    unavailable,
    openapi_calls.expect(defect, of, 500, good),
    openapi_calls.expect(context, of, 403, unsigned),
    ungranted(context, of, request),
    ..made(context, of, request, as_local)
  ])
}

/// A person of a company who has not let the hub ask about them while away.
fn ungranted(
  context: Context,
  of: Operation,
  request: Request,
) -> #(Int, String) {
  let #(of_company, browser, _) = api_session_support.company(context, "New")
  let wanted = key_support.wanted("ci", "read", 1)
  let good = signed_by(browser, simulate.json_body(request, wanted))
  let answer = openapi_calls.expect(of_company, of, 409, good)
  assert string.contains(answer.1, "background_grant_needed")
  answer
}

fn revoke(of: Operation) -> Nil {
  use db <- support.with_database
  let context = support.hub(db, None)
  let browser = api_session_support.sign_in(context)
  let #(_, id) = key_support.of_local_user(context, "read")
  let path = "/api/v1/keys/" <> id
  let request = as_local(simulate.request(Delete, path))
  let try = fn(status, request) {
    openapi_calls.expect(context, of, status, request)
  }
  use away <- broken.database_away(context)
  let unavailable = openapi_calls.expect(away, of, 503, request)
  use defect <- broken.database_defect(context)
  openapi_calls.covered(of, [
    unavailable,
    openapi_calls.expect(defect, of, 500, request),
    try(401, openapi_calls.without_token(request)),
    try(403, api_session_support.ask(browser, Delete, path)),
    try(404, as_local(simulate.request(Delete, "/api/v1/keys/none"))),
    try(200, request),
    try(200, request),
  ])
}

fn create_of_team(of: Operation) -> Nil {
  use db <- support.with_database
  let context = support.hub(db, None)
  use of_company, browser, person <- key_support.with_administrator(context)
  let team = company_people.team_of(db, person, person)
  let path = "/api/v1/teams/" <> team <> "/keys"
  let request = simulate.request(Post, path)
  let signed = signed_by(browser, _)
  let good =
    signed(simulate.json_body(request, key_support.wanted("bot", "write", 1)))
  let unknown =
    signed(simulate.json_body(
      simulate.request(Post, "/api/v1/teams/none/keys"),
      key_support.wanted("bot", "write", 1),
    ))
  let by_nobody =
    as_a_member(
      of_company,
      simulate.json_body(request, key_support.wanted("bot", "write", 1)),
    )
  use away <- broken.database_away(of_company)
  let unavailable = openapi_calls.expect(away, of, 503, good)
  use defect <- broken.database_defect(of_company)
  openapi_calls.covered(of, [
    unavailable,
    openapi_calls.expect(defect, of, 500, good),
    openapi_calls.expect(of_company, of, 403, by_nobody),
    openapi_calls.expect(of_company, of, 404, unknown),
    ..made(of_company, of, request, signed)
  ])
}

fn signed_by(browser: Browser, request: Request) -> Request {
  api_session_support.with_cookie(request, browser.cookie)
  |> api_session_support.with_key(browser.form_key)
}

/// Somebody who is no administrator.
fn as_a_member(context: Context, request: Request) -> Request {
  let #(_, browser, _) = api_session_support.company(context, "Member")
  signed_by(browser, request)
}
