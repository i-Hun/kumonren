//// The calls of the erasure of a conversation and of a person: success and each
//// error.

import gleam/http.{Delete}
import gleam/http/request as http_request
import gleam/json
import gleam/option.{None}
import gleam/string
import hub/api_session_support.{type Browser}
import hub/company_people
import hub/context.{type Context}
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls
import hub/support
import people
import wisp.{type Request}

/// `root` is the path before the name of a conversation of the local user.
pub fn conversation(
  of: Operation,
  context: Context,
  root: String,
  foreign: String,
) -> Nil {
  support.drain(context)
  let remove = fn(path) {
    openapi_calls.get(path <> "/content")
    |> http_request.set_method(Delete)
  }
  let try = fn(context, status, request) {
    openapi_calls.expect(context, of, status, request)
  }
  let say = fn(name) {
    let text = support.fresh("question")
    let body = [#("text", json.string(text))]
    let path = root <> name <> "/messages"
    let assert #(202, _) =
      support.send(context, openapi_calls.post(path, "r-1", body))
    text
  }
  let quiet = support.fresh("s")
  let _ = say(quiet)
  // No engine holds its turn, so it ends at once and the conversation goes.
  let gone = try(context, 204, remove(root <> quiet))
  let busy = support.fresh("s")
  let question = say(busy)
  let _ = support.claim_until(context, question, 1000)
  use away <- broken.database_away(context)
  let unavailable = try(away, 503, remove(root <> busy))
  use defect <- broken.database_defect(context)
  openapi_calls.covered(of, [
    gone,
    unavailable,
    try(defect, 500, remove(root <> busy)),
    try(context, 401, openapi_calls.without_token(remove(root <> busy))),
    try(
      context,
      403,
      api_session_support.without_form_key(context, remove(root <> busy)),
    ),
    try(context, 404, remove(foreign)),
    try(context, 409, remove(root <> busy)),
    try(context, 422, remove(root <> "a.b")),
  ])
}

pub fn person(of: Operation) -> Nil {
  use database <- support.with_database
  let #(context, admin, admin_id) =
    api_session_support.company(support.hub(database, None), "Admin")
  use <- company_people.appointed(database, admin_id)
  support.drain(context)
  let #(_, bob, bob_id) = api_session_support.company(context, "Bob")
  let #(_, _, carol_id) = api_session_support.company(context, "Carol")
  let ask = fn(browser: Browser, id) {
    let path = string.replace(of.path, "{id}", id)
    api_session_support.ask(browser, Delete, path)
    |> api_session_support.with_key(browser.form_key)
  }
  let try = fn(context, status, request: Request) {
    openapi_calls.expect(context, of, status, request)
  }
  let erased = try(context, 200, ask(admin, carol_id))
  // An engine holds a turn of Bob, so theirs cannot go yet.
  let name = support.fresh("s")
  let question = support.fresh("question")
  let assert #(202, _) =
    support.send(
      context,
      api_session_support.message(bob, name, question)
        |> api_session_support.with_key(bob.form_key),
    )
  let _ = support.claim_until(context, question, 1000)
  use away <- broken.database_away(context)
  let unavailable = try(away, 503, ask(admin, bob_id))
  use defect <- broken.database_defect(context)
  let defect = context.Context(..defect, people: context.people)
  openapi_calls.covered(of, [
    erased,
    unavailable,
    try(defect, 500, ask(admin, bob_id)),
    try(context, 401, openapi_calls.without_token(ask(admin, bob_id))),
    try(context, 403, ask(bob, carol_id)),
    try(
      context,
      403,
      api_session_support.ask(
        admin,
        Delete,
        string.replace(of.path, "{id}", bob_id),
      ),
    ),
    try(context, 404, ask(admin, "nobody")),
    try(context, 409, ask(admin, bob_id)),
    try(context, 404, ask(admin, people.local_user.id <> "x")),
  ])
}
