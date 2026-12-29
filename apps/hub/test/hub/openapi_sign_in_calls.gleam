//// The calls of the operations on website sign-ins: success and each error.

import browser
import gleam/http.{type Method, Delete, Get, Post}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/api_session_support
import hub/browser_setup.{Browser}
import hub/context.{Context}
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls
import hub/support
import mcp_hub
import people
import pog
import wisp.{type Request}
import wisp/simulate

const path = "/api/v1/sign-ins"

pub fn sign_in_operation(of: Operation) -> Nil {
  use database <- support.with_database
  let without = support.hub(database, None)
  let assert Ok(vault) = mcp_hub.vault(string.repeat("v", 32))
  let context =
    Context(
      ..without,
      browser: Some(Browser("http://127.0.0.1:1", "token", vault)),
    )
  let ask = fn(context, status, request) {
    openapi_calls.expect(context, of, status, request)
  }
  let body = [
    #("address", json.string("https://example.com/login")),
    #("username", json.string("ann")),
    #("password", json.string("a-secret-word")),
  ]
  let request = case of.method {
    Get -> openapi_calls.get(path)
    Post -> change(Post, body)
    _ -> change(Delete, body)
  }
  let status = case of.method {
    Get -> 200
    Post -> 201
    _ -> 204
  }
  let shown = ask(context, status, request)
  assert !string.contains(shown.1, "a-secret-word")
  let refused = ask(context, 401, openapi_calls.without_token(request))
  let others = case of.method {
    Get -> {
      assert string.starts_with(shown.1, "{\"sign_ins\":[")
      [ask(without, 404, request)]
    }
    Post -> {
      let bad = change(Post, [#("address", json.string("x")), ..body])
      fill(database)
      let full = [
        api_session_support.without_form_key(context, request)
          |> ask(context, 403, _),
        ask(without, 404, request),
        ask(context, 409, change(Post, another("https://one-more.test"))),
        ask(context, 422, openapi_calls.raw(bad, "{}")),
      ]
      let assert Ok(Nil) = browser.forget(database, people.local_user.id)
      full
    }
    _ -> [
      api_session_support.without_form_key(context, request)
        |> ask(context, 403, _),
      ask(context, 422, openapi_calls.raw(request, "{}")),
    ]
  }
  use away <- broken.database_away(context)
  let unavailable = ask(away, 503, request)
  use defect <- broken.database_defect(context)
  openapi_calls.covered(of, [
    shown,
    refused,
    unavailable,
    ask(defect, 500, request),
    ..others
  ])
}

fn another(address: String) -> List(#(String, json.Json)) {
  [
    #("address", json.string(address)),
    #("username", json.string("ann")),
    #("password", json.string("pw")),
  ]
}

/// Up to the limit of one person.
fn fill(database: pog.Connection) -> Nil {
  use number <- list.each(
    list.repeat(Nil, 100) |> list.index_map(fn(_, i) { i }),
  )
  let origin = "https://" <> int.to_string(number) <> ".full.test"
  // The limit is reached one before the last, with the sign-in saved above.
  let _ =
    browser.save(
      database,
      person: people.local_user.id,
      origin:,
      username: "ann",
      sealed: <<1>>,
    )
  Nil
}

fn change(method: Method, body: List(#(String, json.Json))) -> Request {
  simulate.request(method, path)
  |> simulate.header("authorization", "Bearer " <> support.access_token)
  |> simulate.json_body(json.object(body))
}
