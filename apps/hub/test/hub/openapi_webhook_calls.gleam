//// The calls of the operations on the notifications of a key: success and each
//// error.

import gleam/http.{Delete, Get, Put}
import gleam/http/request
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/context.{type Context, Context}
import hub/key_support
import hub/openapi.{type Operation}
import hub/openapi_calls
import hub/openapi_key_calls
import hub/support
import hub/webhook_support
import people
import webhooks

pub fn webhook_operation(of: Operation) -> Nil {
  use db <- support.with_database
  let context = webhook_support.hub(db, "hooks.example.com")
  let key = key_support.key(context, people.local_user.id).id
  case of.method {
    Get -> read(of, context, key)
    Put -> turn_on(of, context, key)
    Delete -> turn_off(of, context, key)
    _ -> panic as "no calls test for a method of notifications"
  }
}

fn read(of: Operation, context: Context, key_id: String) -> Nil {
  let ask = fn(status, request) {
    openapi_calls.expect(context, of, status, request)
  }
  let plain = webhook_support.read(key_id)
  let quiet = ask(200, plain)
  assert string.contains(quiet.1, "\"url\":null")
  let url = webhook_support.url
  let assert #(200, _) =
    support.send(context, webhook_support.turn_on(key_id, url))
  let assert Ok(Nil) =
    webhooks.add(
      context.db,
      key_id:,
      turn_id: "t1",
      conversation: "orders",
      state: webhooks.Done,
    )
  let shown = ask(200, plain)
  assert string.contains(shown.1, "\"url\":\"" <> url <> "\"")
  assert string.contains(shown.1, "\"type\":\"turn.done\"")
  assert string.contains(shown.1, "\"delivery\":\"pending\"")
  let after = fn(value) { request.set_query(plain, [#("after", value)]) }
  openapi_calls.covered(of, [
    quiet,
    shown,
    ask(200, after("1")),
    ask(422, after("-1")),
    ask(422, after("one")),
    ask(422, after("9223372036854775808")),
    ask(404, webhook_support.read("unknown")),
    ..openapi_key_calls.failures(of, context, plain)
  ])
}

fn turn_on(of: Operation, context: Context, key_id: String) -> Nil {
  let set = fn(context, status, url) {
    let request = webhook_support.turn_on(key_id, url)
    openapi_calls.expect(context, of, status, request)
  }
  let url = webhook_support.url
  let first = set(context, 200, url)
  let again = set(context, 200, url)
  assert support.text_of(first.1, "secret")
    != support.text_of(again.1, "secret")
  let unknown = webhook_support.turn_on("unknown", url)
  let answers = [
    first,
    again,
    set(context, 422, "hooks.example.com"),
    set(context, 422, "https://other.example.com/"),
    set(Context(..context, webhooks: None), 409, url),
    openapi_calls.expect(context, of, 404, unknown),
  ]
  let request = webhook_support.turn_on(key_id, url)
  openapi_calls.covered(
    of,
    list.flatten([
      answers,
      openapi_key_calls.bad_bodies(of, context, request),
      openapi_key_calls.failures(of, context, request),
    ]),
  )
}

fn turn_off(of: Operation, context: Context, key_id: String) -> Nil {
  let ask = fn(status, request) {
    openapi_calls.expect(context, of, status, request)
  }
  let request = webhook_support.turn_off(key_id)
  let failed = openapi_key_calls.failures(of, context, request)
  openapi_calls.covered(of, [
    ask(204, request),
    ask(204, request),
    ask(404, webhook_support.turn_off("unknown")),
    ..failed
  ])
}
