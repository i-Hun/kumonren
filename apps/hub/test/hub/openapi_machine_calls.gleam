//// The public API of a machine, including both sides of a one-shot delivery.

import gleam/http.{type Method, Delete, Get, Post, Put}
import gleam/json
import gleam/option.{None}
import gleam/string
import hub/api_session_support
import hub/context.{type Context}
import hub/key_support
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls
import hub/support
import people
import rights
import session_machines
import wisp.{type Request}
import wisp/simulate

const root = "/api/v1/machines"

fn request(method: Method, path: String, token: String) -> Request {
  simulate.request(method, path)
  |> simulate.header("authorization", "Bearer " <> token)
}

fn registration() -> Request {
  request(Post, root, support.access_token)
  |> simulate.json_body(json.object([]))
}

fn named(name: String) -> Request {
  request(Post, root, support.access_token)
  |> simulate.json_body(json.object([#("name", json.string(name))]))
}

fn selection(name: String, id: String) -> Request {
  request(Put, "/api/v1/sessions/" <> name <> "/machine", support.access_token)
  |> simulate.json_body(json.object([#("id", json.string(id))]))
}

fn revoke(id: String) -> Request {
  request(Delete, root <> "/" <> id, support.access_token)
}

fn claim(credential: String) -> Request {
  request(Post, "/api/v1/machine/claim", credential)
  |> simulate.json_body(json.object([]))
}

fn complete(credential: String, id: String, answer: String) -> Request {
  request(Post, "/api/v1/machine/complete", credential)
  |> simulate.json_body(
    json.object([
      #("id", json.string(id)),
      #("result", json.string(answer)),
    ]),
  )
}

fn failures(
  of: Operation,
  context: Context,
  request: Request,
) -> List(#(Int, String)) {
  let try = fn(status, request) {
    openapi_calls.expect(context, of, status, request)
  }
  let unavailable = {
    use away <- broken.database_away(context)
    openapi_calls.expect(away, of, 503, request)
  }
  let common = [unavailable, try(401, openapi_calls.without_token(request))]
  let failures = case of.method {
    Post | Put -> [
      try(400, openapi_calls.raw(request, "{")),
      try(413, openapi_calls.raw(request, string.repeat("x", 200_001))),
      try(415, simulate.string_body(request, "Hello")),
      try(422, openapi_calls.raw(request, "{\"owner\":\"somebody\"}")),
      ..common
    ]
    _ -> common
  }
  case of.path, of.method {
    "/api/v1/machine/" <> _, _ -> [
      try(
        401,
        simulate.header(
          request,
          "authorization",
          "Bearer " <> support.access_token,
        ),
      ),
      ..failures
    ]
    _, Get -> failures
    _, _ -> [
      try(403, api_session_support.without_form_key(context, request)),
      ..failures
    ]
  }
}

pub fn machine_operation(of: Operation) -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let try = fn(status, request) {
    openapi_calls.expect(context, of, status, request)
  }
  let assert #(201, body) = support.send(context, registration())
  let id = support.text_of(body, "id")
  let credential = support.text_of(body, "credential")
  case of.method, of.path {
    Post, "/api/v1/machines" -> {
      let registered = try(201, registration())
      let other = support.text_of(registered.1, "id")
      assert other != id
      assert support.text_of(registered.1, "credential") != credential
      assert support.send(context, revoke(other)).0 == 204
      openapi_calls.covered(of, [
        registered,
        try(422, named(string.repeat("x", 101))),
        try(422, named("a\u{0000}b")),
        ..failures(of, context, registration())
      ])
    }
    Get, "/api/v1/machines" -> {
      let assert #(201, laptop) =
        support.send(context, named(" Laptop of Ann "))
      let request = openapi_calls.get(root)
      let shown = try(200, request)
      assert string.contains(shown.1, id)
      assert string.contains(shown.1, "\"name\":\"Laptop of Ann\"")
      assert string.contains(shown.1, "\"seen_at\":null")
      assert support.send(context, claim(credential)).0 == 204
      let seen = try(200, request)
      assert string.contains(seen.1, "\"seen_at\":\"20")
      assert !string.contains(shown.1, credential)
      let named_id = support.text_of(laptop, "id")
      assert support.send(context, revoke(named_id)).0 == 204
      openapi_calls.covered(of, [shown, seen, ..failures(of, context, request)])
    }
    Delete, "/api/v1/machines/{id}" -> {
      let failures = failures(of, context, revoke(id))
      let revoked = try(204, revoke(id))
      assert support.send(context, claim(credential)).0 == 401
      openapi_calls.covered(of, [
        revoked,
        try(404, revoke("unknown")),
        ..failures
      ])
    }
    Get, "/api/v1/sessions/{name}/machine" -> {
      let read = fn(name) {
        openapi_calls.get("/api/v1/sessions/" <> name <> "/machine")
      }
      let key = key_support.key(context, people.local_user.id)
      assert key_support.say(context, key, "orders", "orders").0 == 202
      let unknown = try(404, read(key_support.full(key, "orders")))
      key_support.revoke(context, key)
      let name = support.fresh("s")
      let request = read(name)
      assert support.message(context, name, "Hello").0 == 202
      let none = try(200, request)
      assert support.send(context, selection(name, id)).0 == 204
      let chosen = try(200, request)
      assert support.text_of(chosen.1, "id") == id
      let defect = broken.owner_fails(context, rights.Failed("synthetic"))
      openapi_calls.covered(of, [
        unknown,
        none,
        chosen,
        try(422, read("a.b")),
        openapi_calls.expect(defect, of, 500, request),
        ..failures(of, context, request)
      ])
    }
    Put, "/api/v1/sessions/{name}/machine" -> {
      let name = support.fresh("s")
      let request = selection(name, id)
      let unknown = try(404, request)
      assert support.message(context, name, "Hello").0 == 202
      let defect = broken.owner_fails(context, rights.Failed("synthetic"))
      openapi_calls.covered(of, [
        unknown,
        try(204, request),
        try(204, selection(name, "")),
        try(404, selection(name, "unknown")),
        try(422, selection(name, "\u{0000}")),
        openapi_calls.expect(defect, of, 500, request),
        ..failures(of, context, request)
      ])
    }
    Post, "/api/v1/machine/claim" -> {
      let request = claim(credential)
      let idle = try(204, request)
      let failures = failures(of, context, request)
      let delivery = offer(context, id)
      let given = try(200, request)
      assert support.text_of(given.1, "id") == delivery
      assert support.text_of(given.1, "command") == "pwd"
      let once = try(204, request)
      openapi_calls.covered(of, [idle, given, once, ..failures])
    }
    Post, "/api/v1/machine/complete" -> {
      let delivery = offer(context, id)
      assert support.send(context, claim(credential)).0 == 200
      let send = fn(answer) { complete(credential, delivery, answer) }
      let request = send("exit 0\n/tmp")
      let failures = failures(of, context, request)
      openapi_calls.covered(of, [
        try(422, send("bad\u{0000}result")),
        try(422, send(string.repeat("é", 8001))),
        try(204, send("exit 0\n" <> string.repeat("x", 15_993))),
        try(409, request),
        ..failures
      ])
    }
    _, path -> panic as { "no calls test for " <> path }
  }
  case of.method {
    Delete -> Nil
    _ -> {
      assert support.send(context, revoke(id)).0 == 204
    }
  }
}

fn offer(context: Context, machine: String) -> String {
  let name = support.fresh("s")
  let text = support.fresh("question")
  assert support.message(context, name, text).0 == 202
  assert support.send(context, selection(name, machine)).0 == 204
  let #(_, body) = support.claim_until(context, text, 1000)
  let turn = support.text_of(body, "turn_id")
  let assert Ok(delivery) =
    session_machines.offer(
      context.database,
      people.local_user.id,
      name,
      turn,
      1,
      "call",
      "pwd",
    )
  delivery
}
