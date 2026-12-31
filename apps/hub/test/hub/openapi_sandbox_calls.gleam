//// The calls of the operations that tell how a sandbox runs or ended: success
//// and each error.

import gleam/http.{Get}
import gleam/option.{None}
import gleam/string
import hub/api_session_support.{type Browser}
import hub/company_people
import hub/context.{type Context}
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls
import hub/sandbox_launcher_support as launcher
import hub/support
import pog
import wisp.{type Request}

pub fn sandbox_operation(of: Operation) -> Nil {
  use database <- support.with_database
  let #(context, admin, admin_id) =
    api_session_support.company(support.hub(database, None), "Admin")
  let #(_, bob, bob_id) = api_session_support.company(context, "Bob")
  use context <- appointed(database, context, admin_id)
  use with_launcher, _ <- launcher.with_launcher(context, launcher.killed)
  case of.path {
    "/api/v1/sandbox" -> own(of, context, with_launcher, admin)
    "/api/v1/people/{id}/sandbox" ->
      of_person(of, context, with_launcher, admin, bob, bob_id)
    path -> panic as { "no calls test for " <> path }
  }
}

fn appointed(
  database: pog.Connection,
  context: Context,
  id: String,
  run: fn(Context) -> Nil,
) -> Nil {
  company_people.appointed(database, id, fn() { run(context) })
}

fn own(of: Operation, plain: Context, context: Context, admin: Browser) -> Nil {
  let ask = api_session_support.ask(admin, Get, of.path)
  let try = fn(context, status, request) {
    openapi_calls.expect(context, of, status, request)
  }
  use away <- broken.database_away(context)
  let unavailable = try(away, 503, ask)
  use defect <- broken.database_defect(context)
  openapi_calls.covered(of, [
    unavailable,
    try(defect, 500, ask),
    try(context, 200, ask),
    try(context, 401, openapi_calls.without_token(ask)),
    try(plain, 409, ask),
  ])
}

fn of_person(
  of: Operation,
  plain: Context,
  context: Context,
  admin: Browser,
  bob: Browser,
  bob_id: String,
) -> Nil {
  let at = fn(browser, id) -> Request {
    let path = string.replace(of.path, "{id}", id)
    api_session_support.ask(browser, Get, path)
  }
  let ask = at(admin, bob_id)
  let try = fn(context, status, request) {
    openapi_calls.expect(context, of, status, request)
  }
  use away <- broken.database_away(context)
  let unavailable = try(away, 503, ask)
  use defect <- broken.database_defect(context)
  openapi_calls.covered(of, [
    unavailable,
    try(defect, 500, ask),
    try(context, 200, ask),
    try(context, 401, openapi_calls.without_token(ask)),
    try(context, 403, at(bob, bob_id)),
    try(context, 404, at(admin, "nobody")),
    try(plain, 409, ask),
  ])
}
