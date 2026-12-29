//// The calls of the operation that reads the action log: success and each
//// error.

import gleam/http.{Get}
import gleam/option.{None}
import hub/api_session_support
import hub/company_people
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls
import hub/support

pub fn audit_operation(of: Operation) -> Nil {
  use database <- support.with_database
  let #(context, admin, id) =
    api_session_support.company(support.hub(database, None), "Admin")
  use <- company_people.appointed(database, id)
  let ask = fn(who, query) {
    api_session_support.ask(who, Get, of.path <> query)
  }
  let #(_, bob, _) = api_session_support.company(context, "Bob")
  let try = fn(context, status, request) {
    openapi_calls.expect(context, of, status, request)
  }
  use away <- broken.database_away(context)
  let unavailable = try(away, 503, ask(admin, ""))
  use defect <- broken.database_defect(context)
  openapi_calls.covered(of, [
    unavailable,
    try(defect, 500, ask(admin, "")),
    try(context, 200, ask(admin, "")),
    try(context, 200, ask(admin, "?format=jsonl&limit=1")),
    try(context, 401, openapi_calls.without_token(ask(admin, ""))),
    try(context, 403, ask(bob, "")),
    try(context, 404, ask(admin, "?team=nobody-has-this")),
    try(context, 422, ask(admin, "?limit=many")),
  ])
}
