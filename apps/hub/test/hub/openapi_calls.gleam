//// What the calls of every operation share.

import gleam/http.{Get}
import gleam/int
import gleam/json
import gleam/list
import hub/context.{type Context}
import hub/openapi.{type Operation}
import hub/support
import wisp.{type Request}
import wisp/simulate

/// Calls, checks the status and remembers it.
pub fn expect(
  context: Context,
  of: Operation,
  status: Int,
  request: Request,
) -> #(Int, String) {
  let #(found, body) = openapi.call(context, of, request)
  assert found == status as body
  #(status, body)
}

pub fn covered(of: Operation, answers: List(#(Int, String))) -> Nil {
  let seen =
    list.map(answers, fn(answer) { answer.0 })
    |> list.unique
    |> list.sort(int.compare)
  assert seen == openapi.documented_statuses(openapi.document(), of)
}

pub fn get(path: String) -> Request {
  simulate.request(Get, path)
  |> simulate.header("authorization", "Bearer " <> support.access_token)
}

pub fn post(
  path: String,
  key: String,
  body: List(#(String, json.Json)),
) -> Request {
  support.post(path, support.access_token, key, body)
}

pub fn switch_model(path: String) -> Request {
  post(path, "switch", [
    #("text", json.string("Hello")),
    #("model", json.string("another")),
  ])
}

pub fn without_token(request: Request) -> Request {
  simulate.header(request, "authorization", "Bearer wrong")
}

pub fn raw(request: Request, text: String) -> Request {
  simulate.string_body(request, text)
  |> simulate.header("content-type", "application/json")
}

/// A message with so many files that the conversation does not have.
pub fn with_unknown_file(path: String, count: Int) -> Request {
  let ids =
    list.repeat(Nil, count)
    |> list.index_map(fn(_, index) { "file-" <> int.to_string(index) })
  post(path, "r-3", [
    #("text", json.string("Hello")),
    #("files", json.array(ids, json.string)),
  ])
}
