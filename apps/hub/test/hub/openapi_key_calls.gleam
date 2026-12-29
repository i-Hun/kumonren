//// The calls of the operations on the keys of a person: success and each error.

import gleam/http.{type Method, Delete, Get, Post, Put}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/api_session_support
import hub/company_people
import hub/context.{type Context}
import hub/key_support
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls
import hub/support
import people
import rights
import wisp.{type Request}
import wisp/simulate

pub fn key_operation(of: Operation) -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  case of.method, of.path {
    Get, "/api/v1/keys" -> index(of, context)
    Post, "/api/v1/keys" -> create(of, context)
    Post, "/api/v1/teams/{team}/keys" -> create_of_team(of, context)
    Put, "/api/v1/keys/{id}" -> change(of, context)
    Delete, "/api/v1/keys/{id}" -> revoke(of, context)
    _, path -> panic as { "no calls test for " <> path }
  }
}

fn call(method: Method, path: String) -> Request {
  simulate.request(method, "/api/v1/keys" <> path)
  |> simulate.header("authorization", "Bearer " <> support.access_token)
}

fn ask(
  context: Context,
  of: Operation,
  status: Int,
  request: Request,
) -> #(Int, String) {
  openapi_calls.expect(context, of, status, request)
}

/// No token, a browser without its form key where something changes, a database
/// that is away and one without tables.
pub fn failures(
  of: Operation,
  context: Context,
  request: Request,
) -> List(#(Int, String)) {
  let away = {
    use context <- broken.database_away(context)
    ask(context, of, 503, request)
  }
  let defect = {
    use context <- broken.database_defect(context)
    ask(context, of, 500, request)
  }
  let no_form_key = case of.method == Get {
    True -> []
    False -> {
      let request = api_session_support.without_form_key(context, request)
      [ask(context, of, 403, request)]
    }
  }
  [
    ask(context, of, 401, openapi_calls.without_token(request)),
    away,
    defect,
    ..no_form_key
  ]
}

/// The refusals of a body that every writing operation shares.
pub fn bad_bodies(
  of: Operation,
  context: Context,
  request: Request,
) -> List(#(Int, String)) {
  let long = json.object([#("name", json.string(string.repeat("a", 200_000)))])
  [
    ask(context, of, 400, openapi_calls.raw(request, "{")),
    ask(context, of, 413, simulate.json_body(request, long)),
    ask(context, of, 415, simulate.string_body(request, "Hello")),
    ask(context, of, 422, simulate.json_body(request, json.object([]))),
  ]
}

fn index(of: Operation, context: Context) -> Nil {
  let key = key_support.key(context, people.local_user.id)
  let quiet = ask(context, of, 200, call(Get, ""))
  assert string.contains(quiet.1, "\"id\":\"" <> key.id <> "\"")
  assert key_support.read(context, key, "sessions/orders").0 == 404
  let shown = ask(context, of, 200, call(Get, ""))
  assert string.contains(shown.1, "\"works_while_away\":true")
  key_support.revoke(context, key)
  let after = ask(context, of, 200, call(Get, ""))
  assert !string.contains(after.1, key.id)
  openapi_calls.covered(of, [shown, ..failures(of, context, call(Get, ""))])
}

fn wanted(more: List(#(String, Json))) -> Json {
  [
    #("name", json.string("Nightly report")),
    #("days", json.int(30)),
    #("limit_micro", json.int(5_000_000)),
  ]
  |> list.filter(fn(field) { list.key_find(more, field.0) == Error(Nil) })
  |> list.append(more)
  |> json.object
}

fn create(of: Operation, context: Context) -> Nil {
  let request = fn(key, more) {
    call(Post, "")
    |> simulate.header("idempotency-key", key)
    |> simulate.json_body(wanted(more))
  }
  let once = support.fresh("k")
  let first = ask(context, of, 200, request(once, []))
  let again = ask(context, of, 200, request(once, []))
  assert support.text_of(again.1, "id") == support.text_of(first.1, "id")
  assert support.text_of(again.1, "secret")
    != support.text_of(first.1, "secret")
  let other = [#("name", json.string("Another"))]
  let new = fn(status, name, value) {
    ask(context, of, status, request(support.fresh("k"), [#(name, value)]))
  }
  let answers = [
    first,
    again,
    ask(context, of, 409, request(once, other)),
    new(404, "team", json.string(support.fresh("t"))),
    new(404, "agent", json.string("company/" <> support.fresh("a"))),
    new(404, "agent", json.string("nothing")),
    ask(context, of, 422, request("a.b", [])),
    new(422, "name", json.string(" ")),
    new(422, "name", json.string("a\nb")),
    new(422, "name", json.string(string.repeat("a", 101))),
    new(422, "days", json.int(0)),
    new(422, "days", json.int(367)),
    new(422, "limit_micro", json.int(0)),
    new(422, "limit_micro", json.int(1_000_000_000_001)),
  ]
  let any = request(support.fresh("k"), [])
  openapi_calls.covered(
    of,
    list.flatten([
      answers,
      bad_bodies(of, context, any),
      failures(of, context, any),
    ]),
  )
}

/// The local user is an administrator only after the first request.
fn create_of_team(of: Operation, context: Context) -> Nil {
  let store = rights.postgres(context.database)
  let local = people.local_user.id
  let assert Ok(Nil) =
    rights.remove_person(store, member: local, by: "installation")
  let request = fn(team, key, more) {
    simulate.request(Post, "/api/v1/teams/" <> team <> "/keys")
    |> simulate.header("authorization", "Bearer " <> support.access_token)
    |> simulate.header("idempotency-key", key)
    |> simulate.json_body(wanted(more))
  }
  let forbidden = ask(context, of, 403, request("ops", "k", []))
  let assert Ok(_) = rights.first_administrator(store, person: local)
  let team = company_people.team_of(context.database, local, local)
  let once = support.fresh("k")
  let first = ask(context, of, 200, request(team, once, []))
  let again = ask(context, of, 200, request(team, once, []))
  assert support.text_of(again.1, "id") == support.text_of(first.1, "id")
  let new = fn(status, name, value) {
    let key = support.fresh("k")
    ask(context, of, status, request(team, key, [#(name, value)]))
  }
  let any = request(team, support.fresh("k"), [])
  let other = [#("name", json.string("Another"))]
  let answers = [
    forbidden,
    first,
    again,
    ask(context, of, 404, request("no-such-team", "k", [])),
    ask(context, of, 409, request(team, once, other)),
    ask(context, of, 422, request(team, "a.b", [])),
    new(404, "agent", json.string("company/" <> support.fresh("a"))),
    new(422, "agent", json.string("a\u{0000}")),
    new(422, "name", json.string(" ")),
    new(422, "days", json.int(367)),
    new(422, "limit_micro", json.int(0)),
  ]
  openapi_calls.covered(
    of,
    list.flatten([
      answers,
      bad_bodies(of, context, any),
      failures(of, context, any),
    ]),
  )
  let assert Ok(Nil) =
    rights.remove_person(store, member: local, by: "installation")
  Nil
}

fn change(of: Operation, context: Context) -> Nil {
  let key = key_support.key(context, people.local_user.id)
  let theirs = company_people.someone(context.database, "Stranger").id
  let theirs = key_support.key(context, theirs)
  let request = fn(id, limit) {
    call(Put, "/" <> id)
    |> simulate.json_body(json.object([#("limit_micro", json.int(limit))]))
  }
  let done = ask(context, of, 204, request(key.id, 7_000_000))
  let listed = support.send(context, call(Get, ""))
  assert string.contains(listed.1, "\"limit_micro\":7000000")
  let answers = [
    done,
    ask(context, of, 404, request(theirs.id, 1)),
    ask(context, of, 422, request(key.id, 0)),
  ]
  openapi_calls.covered(
    of,
    list.flatten([
      answers,
      bad_bodies(of, context, request(key.id, 1)),
      failures(of, context, request(key.id, 1)),
    ]),
  )
  key_support.revoke(context, key)
}

fn revoke(of: Operation, context: Context) -> Nil {
  let key = key_support.key(context, people.local_user.id)
  let request = call(Delete, "/" <> key.id)
  let failed = failures(of, context, request)
  let done = ask(context, of, 204, request)
  assert ask(context, of, 204, request) == done
  let unknown = ask(context, of, 404, call(Delete, "/unknown"))
  openapi_calls.covered(of, [done, unknown, ..failed])
}
