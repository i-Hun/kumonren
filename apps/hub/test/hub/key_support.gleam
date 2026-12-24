//// Keys and the requests that carry them.

import gleam/http.{type Method, Post}
import gleam/http/request.{type Request as HttpRequest}
import gleam/json
import gleam/option.{Some}
import hub/api_session_support.{type Browser}
import hub/company_people
import hub/context.{type Context}
import hub/support
import rights
import wisp
import wisp/simulate

pub fn wanted(name: String, access: String, days: Int) -> json.Json {
  json.object([
    #("name", json.string(name)),
    #("access", json.string(access)),
    #("days", json.int(days)),
  ])
}

/// The secret and the id of a new key of the local user.
pub fn of_local_user(context: Context, access: String) -> #(String, String) {
  let request =
    simulate.request(Post, "/api/v1/keys")
    |> simulate.header("authorization", "Bearer " <> support.access_token)
    |> simulate.json_body(wanted("script", access, 30))
  let assert #(201, body) = support.send(context, request)
  #(support.text_of(body, "secret"), support.text_of(body, "id"))
}

pub fn with(
  request: HttpRequest(wisp.Connection),
  secret: String,
) -> HttpRequest(wisp.Connection) {
  simulate.header(request, "authorization", "Bearer " <> secret)
}

pub fn ask(
  secret: String,
  method: Method,
  path: String,
) -> HttpRequest(wisp.Connection) {
  simulate.request(method, path) |> with(secret)
}

/// A hub of a company with an administrator in a browser. They are one no
/// longer when `run` returns.
pub fn with_administrator(
  context: Context,
  run: fn(Context, Browser, String) -> Nil,
) -> Nil {
  use first <- company_people.with_administrator(context.db)
  let #(of_company, browser, person) =
    api_session_support.company(context, "Keeper")
  let store = rights.postgres(context.db)
  let assert Ok(_) =
    rights.change_role(
      store,
      scope: "company",
      member: person,
      role: Some(rights.Lead),
      seen: 0,
      person: first,
    )
  run(of_company, browser, person)
  let assert Ok(Nil) =
    rights.remove_person(store, member: person, by: "installation")
  Nil
}
