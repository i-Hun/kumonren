//// The calls of the operations on the session of a browser: success and each
//// error.

import gleam/http.{Delete, Get, Post}
import gleam/json
import gleam/option.{None}
import gleam/string
import hub/api_session_support.{ask, company, sign_in, sign_in_request, with_key}
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls.{covered, expect, get, raw, without_token}
import hub/support
import wisp/simulate

pub fn session_operation(of: Operation) {
  case of.method, of.path {
    Get, "/api/v1/sign-in" -> ways(of)
    Post, "/api/v1/browser-session" -> start(of)
    Delete, "/api/v1/browser-session" -> end(of)
    Get, "/api/v1/me" -> me(of)
    _, path -> panic as { "no calls test for " <> path }
  }
}

fn ways(of: Operation) {
  use db <- support.with_database
  let context = support.hub(db, None)
  let request = simulate.request(Get, of.path)
  let #(of_company, _, _) = company(context, "Ada")
  covered(of, [
    expect(context, of, 200, request),
    expect(of_company, of, 200, request),
  ])
}

fn start(of: Operation) {
  use db <- support.with_database
  let context = support.hub(db, None)
  let request = sign_in_request(support.access_token)
  let try = fn(context, status, request) {
    expect(context, of, status, request)
  }
  let #(of_company, _, _) = company(context, "Ada")
  let long = sign_in_request(string.repeat("a", 200_000))
  let without = simulate.json_body(request, json.object([]))
  use away <- broken.database_away(context)
  let unavailable = try(away, 503, request)
  use defect <- broken.database_defect(context)
  covered(of, [
    unavailable,
    try(context, 200, request),
    try(context, 400, raw(request, "{")),
    try(context, 401, sign_in_request("wrong")),
    try(of_company, 409, request),
    try(context, 413, long),
    try(context, 415, simulate.string_body(request, "Hello")),
    try(context, 422, without),
    try(defect, 500, request),
  ])
}

fn end(of: Operation) {
  use db <- support.with_database
  let context = support.hub(db, None)
  let browser = sign_in(context)
  let request = ask(browser, Delete, of.path)
  let signed = with_key(request, browser.form_key)
  let try = fn(context, status, request) {
    expect(context, of, status, request)
  }
  let by_token =
    simulate.header(request, "authorization", "Bearer " <> support.access_token)
  use away <- broken.database_away(context)
  let unavailable = try(away, 503, signed)
  use defect <- broken.database_defect(context)
  covered(of, [
    unavailable,
    try(defect, 500, signed),
    try(context, 401, without_token(request)),
    try(context, 403, request),
    try(context, 409, by_token),
    try(context, 204, signed),
    try(context, 204, signed),
  ])
}

fn me(of: Operation) {
  use db <- support.with_database
  let context = support.hub(db, None)
  let request = ask(sign_in(context), Get, of.path)
  use away <- broken.database_away(context)
  let unavailable = expect(away, of, 503, request)
  use defect <- broken.database_defect(context)
  covered(of, [
    unavailable,
    expect(defect, of, 500, request),
    expect(context, of, 200, request),
    expect(context, of, 200, get(of.path)),
    expect(context, of, 401, without_token(request)),
  ])
}

pub fn agents(of: Operation) {
  use db <- support.with_database
  let context = support.hub(db, None)
  let request = get(of.path)
  use away <- broken.database_away(context)
  let unavailable = expect(away, of, 503, request)
  use defect <- broken.database_defect(context)
  covered(of, [
    unavailable,
    expect(defect, of, 500, request),
    expect(context, of, 200, request),
    expect(context, of, 401, without_token(request)),
  ])
}
