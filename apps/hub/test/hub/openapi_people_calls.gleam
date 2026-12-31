//// The calls of the operations on the people of the company: success and each
//// error.

import gleam/http.{Get, Put}
import gleam/json
import gleam/option.{None}
import gleam/string
import hub/api_session_support
import hub/company_people
import hub/context.{type Context, Context}
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls
import hub/support
import people
import wisp.{type Request}
import wisp/simulate

pub fn people_operation(of: Operation) -> Nil {
  case of.method, of.path {
    Get, "/api/v1/people" -> index(of)
    Put, "/api/v1/people/{id}/access" -> decide(of)
    Put, "/api/v1/people/{id}/auditor" -> role(of, "auditor")
    Put, "/api/v1/people/{id}/operator" -> role(of, "operator")
    _, path -> panic as { "no calls test for " <> path }
  }
}

/// A company with one administrator, whose browser it is.
fn with_company(
  run: fn(Context, api_session_support.Browser, String) -> Nil,
) -> Nil {
  use database <- support.with_database
  let #(context, browser, id) =
    api_session_support.company(support.hub(database, None), "Admin")
  company_people.appointed(database, id, fn() { run(context, browser, id) })
}

fn index(of: Operation) -> Nil {
  use context, admin, _ <- with_company
  let ask = api_session_support.ask(_, Get, of.path)
  let #(_, bob, _) = api_session_support.company(context, "Bob")
  let try = fn(context, status, request) {
    openapi_calls.expect(context, of, status, request)
  }
  use away <- broken.database_away(context)
  let unavailable = try(away, 503, ask(admin))
  use defect <- broken.database_defect(context)
  openapi_calls.covered(of, [
    unavailable,
    try(defect, 500, ask(admin)),
    try(context, 200, ask(admin)),
    try(context, 401, openapi_calls.without_token(ask(admin))),
    try(context, 403, ask(bob)),
  ])
}

fn decide(of: Operation) -> Nil {
  use context, admin, admin_id <- with_company
  let #(_, bob, bob_id) = api_session_support.company(context, "Bob")
  let put = fn(id) {
    let path = string.replace(of.path, "{id}", id)
    api_session_support.ask(admin, Put, path)
    |> simulate.json_body(json.object([#("admitted", json.bool(False))]))
  }
  let keyed = fn(request: Request) {
    api_session_support.with_key(request, admin.form_key)
  }
  let request = keyed(put(bob_id))
  let by_bob =
    api_session_support.with_cookie(put(bob_id), bob.cookie)
    |> api_session_support.with_key(bob.form_key)
  let try = fn(context, status, request) {
    openapi_calls.expect(context, of, status, request)
  }
  use away <- broken.database_away(context)
  let unavailable = try(away, 503, request)
  // The session is good, and only the decision meets the defect.
  use defect <- broken.database_defect(context)
  let defect = Context(..defect, people: context.people)
  openapi_calls.covered(of, [
    unavailable,
    try(defect, 500, request),
    try(context, 400, openapi_calls.raw(request, "{")),
    try(context, 401, openapi_calls.without_token(request)),
    try(context, 403, put(bob_id)),
    try(context, 403, by_bob),
    try(context, 404, keyed(put("nobody"))),
    try(context, 404, keyed(put("a%00b"))),
    try(context, 409, keyed(put(admin_id))),
    try(context, 409, keyed(put(people.local_user.id))),
    try(context, 413, openapi_calls.raw(request, string.repeat(" ", 200_001))),
    try(context, 415, simulate.string_body(request, "Hello")),
    try(context, 422, simulate.json_body(request, json.object([]))),
    try(
      context,
      422,
      simulate.json_body(
        request,
        json.object([#("admitted", json.string("yes"))]),
      ),
    ),
    try(context, 200, request),
    try(context, 200, request),
  ])
}

fn role(of: Operation, field: String) -> Nil {
  use context, admin, admin_id <- with_company
  let #(_, bob, bob_id) = api_session_support.company(context, "Bob")
  let put = fn(id) {
    let path = string.replace(of.path, "{id}", id)
    api_session_support.ask(admin, Put, path)
    |> simulate.json_body(json.object([#(field, json.bool(True))]))
  }
  let keyed = fn(request: Request) {
    api_session_support.with_key(request, admin.form_key)
  }
  let request = keyed(put(bob_id))
  let by_bob =
    api_session_support.with_cookie(put(bob_id), bob.cookie)
    |> api_session_support.with_key(bob.form_key)
  let try = fn(context, status, request) {
    openapi_calls.expect(context, of, status, request)
  }
  let waiting = company_people.waiting(context.database, "Zoe").id
  use away <- broken.database_away(context)
  let unavailable = try(away, 503, request)
  use defect <- broken.database_defect(context)
  let defect = Context(..defect, people: context.people)
  openapi_calls.covered(of, [
    unavailable,
    try(defect, 500, request),
    try(context, 400, openapi_calls.raw(request, "{")),
    try(context, 401, openapi_calls.without_token(request)),
    try(context, 403, put(bob_id)),
    try(context, 403, by_bob),
    try(context, 404, keyed(put("nobody"))),
    try(context, 409, keyed(put(admin_id))),
    try(context, 409, keyed(put(people.local_user.id))),
    try(context, 413, openapi_calls.raw(request, string.repeat(" ", 200_001))),
    try(context, 415, simulate.string_body(request, "Hello")),
    try(context, 422, simulate.json_body(request, json.object([]))),
    try(context, 422, keyed(put(waiting))),
    try(context, 200, request),
    try(context, 200, request),
  ])
}
