//// The files of a card and the proposal for it: success and each error, the
//// same for both boards.

import files
import gleam/http.{Delete, Get, Post}
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/api_session_support
import hub/context.{Context}
import hub/openapi.{type Operation}
import hub/openapi_calls as calls
import hub/support
import hub/team_board_support.{type World}
import models
import wisp.{type Request}
import wisp/simulate

/// `failures` are what every operation of this board may answer.
pub type Failures =
  fn(Request) -> List(#(Int, String))

pub fn card_calls(
  of: Operation,
  world: World,
  root: String,
  failures: Failures,
) -> Nil {
  case of.method, string.ends_with(of.path, "/files") {
    Get, True -> list_files(of, world, root, failures)
    Post, True -> upload(of, world, root, failures)
    Get, False -> download(of, world, root, failures)
    Post, False -> proposal(of, world, root, failures)
    Delete, False -> remove(of, world, root, failures)
    _, _ -> panic as { "no calls test for " <> of.path }
  }
}

fn card(
  world: World,
  root: String,
  model: List(#(String, json.Json)),
) -> String {
  let request =
    calls.post(root, support.fresh("card"), [
      #("title", json.string("Task")),
      ..model
    ])
  let assert #(200, body) = support.send(world.context, request)
  root <> "/" <> team_board_support.text(body, ["task", "id"])
}

fn sending(card: String, name: String, content: BitArray) -> Request {
  simulate.request(Post, card <> "/files?name=" <> name)
  |> simulate.header("authorization", "Bearer " <> support.access_token)
  |> simulate.bit_array_body(content)
}

fn list_files(
  of: Operation,
  world: World,
  root: String,
  failures: Failures,
) -> Nil {
  let try = fn(status, request) {
    calls.expect(world.context, of, status, request)
  }
  let request = calls.get(card(world, root, []) <> "/files")
  calls.covered(of, [
    try(200, request),
    try(404, calls.get(root <> "/missing/files")),
    try(422, calls.get(root <> "/a%20b/files")),
    ..failures(request)
  ])
}

fn upload(
  of: Operation,
  world: World,
  root: String,
  failures: Failures,
) -> Nil {
  let try = fn(status, request) {
    calls.expect(world.context, of, status, request)
  }
  let url = card(world, root, [])
  let request = sending(url, "a.csv", <<"a":utf8>>)
  let over = <<0:size({ { files.byte_limit + 1 } * 8 })>>
  calls.covered(of, [
    try(200, request),
    try(403, api_session_support.without_form_key(world.context, request)),
    try(404, sending(root <> "/missing", "a.csv", <<"a":utf8>>)),
    try(413, sending(url, "a.csv", over)),
    try(422, sending(url, "a.csv", <<>>)),
    ..failures(request)
  ])
}

fn download(
  of: Operation,
  world: World,
  root: String,
  failures: Failures,
) -> Nil {
  let try = fn(status, request) {
    calls.expect(world.context, of, status, request)
  }
  let url = card(world, root, [])
  let assert #(200, kept) =
    support.send(world.context, sending(url, "a.csv", <<"a,b":utf8>>))
  let request = calls.get(url <> "/files/" <> support.text_of(kept, "id"))
  let done = try(200, request)
  assert done.1 == "a,b"
  calls.covered(of, [
    done,
    try(404, calls.get(url <> "/files/other")),
    try(422, calls.get(root <> "/a%20b/files/other")),
    ..failures(request)
  ])
}

fn remove(
  of: Operation,
  world: World,
  root: String,
  failures: Failures,
) -> Nil {
  let try = fn(status, request) {
    calls.expect(world.context, of, status, request)
  }
  let url = card(world, root, [])
  let assert #(200, kept) =
    support.send(world.context, sending(url, "a.csv", <<"a":utf8>>))
  let deleting = fn(path) {
    simulate.request(Delete, path)
    |> simulate.header("authorization", "Bearer " <> support.access_token)
  }
  let request = deleting(url <> "/files/" <> support.text_of(kept, "id"))
  calls.covered(of, [
    try(403, api_session_support.without_form_key(world.context, request)),
    try(204, request),
    try(404, request),
    try(422, deleting(root <> "/a%20b/files/other")),
    ..failures(request)
  ])
}

fn proposal(
  of: Operation,
  world: World,
  root: String,
  failures: Failures,
) -> Nil {
  let answering = fn(content) {
    let answer =
      json.object([
        #("content", json.string(content)),
        #("tool_calls", json.preprocessed_array([])),
        #("cut", json.bool(False)),
      ])
      |> json.to_string
    let provider =
      models.provider(fn(_) {
        Ok(models.Answer(world.context.model, answer, 100, 10, 0, 0))
      })
    Context(..world.context, provider: Some(provider))
  }
  let context =
    answering("{\"cards\":[{\"title\":\"Clear\",\"body\":\"Text\"}]}")
  let unreadable = answering("I would rather chat")
  let try = fn(status, request) { calls.expect(context, of, status, request) }
  let chosen = [#("model", json.string(world.context.model))]
  let ask = fn(url, key) { calls.post(url <> "/proposal", key, []) }
  let request = ask(card(world, root, chosen), "idea")
  calls.covered(
    of,
    list.flatten([
      [
        try(200, request),
        try(403, api_session_support.without_form_key(context, request)),
        try(404, ask(root <> "/missing", "k")),
        calls.expect(
          unreadable,
          of,
          409,
          ask(card(world, root, chosen), "unreadable"),
        ),
        try(422, ask(card(world, root, chosen), "a.b")),
      ],
      failures(request),
    ]),
  )
}
