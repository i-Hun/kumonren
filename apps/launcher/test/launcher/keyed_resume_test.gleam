//// The new keyed protocol, with an in-process hub and a synthetic producer.

import ffi
import gleam/bit_array
import gleam/dict.{type Dict}
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/http.{Post}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import identity
import launcher/hosts
import launcher/operation.{type Post as HubPost}
import launcher/router.{type Context, Context}
import sandbox
import wisp.{type Request, type Response}
import wisp/simulate

const token = "synthetic-launcher-token"

const proof = "synthetic-turn-proof"

const call_id = "synthetic-call-bookmark"

const name = "a-1"

const host = "state.example.invalid"

const hub = "https://hub.example.invalid"

const prefix = hub <> "/internal/v1/sandbox-operations/"

const admitted = <<"{\"hosts\":[\"state.example.invalid\"]}">>

type Event {
  Callback(String, Dict(String, String))
  Producer
}

fn context(
  book: hosts.Book,
  ceiling: String,
  run: fn(String) -> sandbox.Output,
) -> Context {
  let assert Ok(ceiling) = sandbox.hosts(ceiling)
  Context(
    counted: fn(work) { work() },
    start: fn(_, _) { panic as "unexpected start" },
    stop: fn(_) { panic as "unexpected stop" },
    remove: fn(_) { panic as "unexpected remove" },
    state: fn(_) { Ok(sandbox.Stopped) },
    run: fn(name, text, _, allowed, review) {
      use <- hosts.with(book, name, allowed.hosts, sandbox.NotRunning, fn(_) {
        Ok(Nil)
      })
      review(run(text), book, ceiling)
    },
    resume: fn(name, allowed, work) {
      use <- hosts.with(book, name, allowed.hosts, sandbox.NotRunning, fn(_) {
        Ok(Nil)
      })
      work(book, ceiling)
    },
    look: fn(_, _, _) { panic as "unexpected look" },
    diagnose: fn(_) { panic as "unexpected diagnose" },
    ready: fn() { panic as "unexpected probe" },
    token:,
    hub_url: hub,
    gate: None,
  )
}

fn hub_post(events: Subject(Event), answer: HubPost) -> HubPost {
  fn(url, headers, content_type, body, timeout) {
    assert list.contains(headers, #("authorization", "Bearer " <> token))
    assert content_type == "application/json"
    let assert Ok(fields) =
      json.parse_bits(body, decode.dict(decode.string, decode.string))
    let assert Ok(path) = string.split_once(url, prefix)
    process.send(events, Callback(path.1, fields))
    case path.1 {
      "admit" -> Ok(#(200, [], admitted))
      "finish" -> Ok(#(204, [], <<>>))
      _ -> answer(path.1, headers, content_type, body, timeout)
    }
  }
}

fn scoped(path: String) -> Request {
  let key = identity.sandbox_key(secret: token, name:)
  simulate.request(Post, "/v1/sandboxes/" <> name <> path)
  |> simulate.header("authorization", "Bearer " <> key)
  |> simulate.header("x-kumonren-turn-id", "turn-a")
  |> simulate.header("x-kumonren-turn-token", proof)
}

fn resume(context: Context, post: HubPost) -> Response {
  scoped("/keyed-resume")
  |> simulate.json_body(json.object([#("call_id", json.string(call_id))]))
  |> router.handle_with(context, post)
}

fn take(from: Subject(Event)) -> Event {
  let assert Ok(event) = process.receive(from, within: 500)
  event
}

fn admission(events: Subject(Event)) -> String {
  let assert Callback("admit", fields) = take(events)
  let assert Ok(id) = dict.get(fields, "operation_id")
  assert fields == dict.from_list(principal(id, [#("action", "command")]))
  id
}

fn principal(
  id: String,
  fields: List(#(String, String)),
) -> List(#(String, String)) {
  [
    #("operation_id", id),
    #("sandbox", name),
    #("turn_id", "turn-a"),
    #("token", proof),
    ..fields
  ]
}

fn finish(events: Subject(Event), id: String) -> Nil {
  assert take(events)
    == Callback("finish", dict.from_list([#("operation_id", id)]))
  assert process.receive(events, within: 0) == Error(Nil)
}

fn book() -> hosts.Book {
  let book = hosts.new()
  let assert Ok(_) = hosts.start(book)
  book
}

fn no_shell(_: String) -> sandbox.Output {
  panic as "resume ran the shell"
}

pub fn the_initial_bookmark_is_not_shell_output_test() -> Nil {
  let events = process.new_subject()
  let context =
    context(book(), host, fn(text) {
      assert !string.contains(text, call_id)
      process.send(events, Producer)
      let payload = <<
        "{\"key\":\"synthetic\",\"host\":\"state.example.invalid\",\"method\":\"GET\",\"path\":\"/synthetic\"}",
      >>
      let encoded = bit_array.base64_encode(payload, True) <> "."
      sandbox.Output(encoded, 0, sandbox.Exited, sandbox.Whole)
    })
  let post =
    hub_post(events, fn(path, _, _, _, _) {
      assert path == "keyed-get"
      Ok(#(202, [], <<>>))
    })
  let response =
    scoped("/commands")
    |> simulate.json_body(
      json.object([
        #("command", json.string("kumonren-get synthetic-producer")),
        #("timeout_seconds", json.int(5)),
        #("call_id", json.string(call_id)),
      ]),
    )
    |> router.handle_with(context, post)
  assert response.status == 202
  assert simulate.read_body(response) == ""
  let id = admission(events)
  assert take(events) == Producer
  let assert Callback("keyed-get", fields) = take(events)
  assert dict.get(fields, "call_id") == Ok(call_id)
  assert dict.get(fields, "operation_id") == Ok(id)
  finish(events, id)
}

pub fn resume_uses_a_fresh_command_admission_and_returns_an_answer_without_shell_test() -> Nil {
  let events = process.new_subject()
  let context = context(book(), host, no_shell)
  let post =
    hub_post(events, fn(path, _, _, _, _) {
      case path {
        "keyed-target" -> Ok(#(200, [], <<host:utf8>>))
        "keyed-resume" -> Ok(#(200, [], <<"201\n{\"saved\":true}">>))
        _ -> panic as "unexpected callback"
      }
    })
  let check = fn() {
    let response = resume(context, post)
    assert response.status == 200
    assert json.parse(
        simulate.read_body(response),
        decode.at(["output"], decode.string),
      )
      == Ok("201\n{\"saved\":true}")
    let id = admission(events)
    assert take(events)
      == Callback(
        "keyed-target",
        dict.from_list(principal(id, [#("call_id", call_id)])),
      )
    assert take(events)
      == Callback(
        "keyed-resume",
        dict.from_list(principal(id, [#("call_id", call_id), #("host", host)])),
      )
    finish(events, id)
    id
  }
  assert check() != check()
}

pub fn a_pending_resume_has_no_output_test() -> Nil {
  let events = process.new_subject()
  let post =
    hub_post(events, fn(path, _, _, _, _) {
      case path {
        "keyed-target" -> Ok(#(200, [], <<host:utf8>>))
        "keyed-resume" -> Ok(#(202, [], <<>>))
        _ -> panic as "unexpected callback"
      }
    })
  let response = resume(context(book(), host, no_shell), post)
  assert response.status == 202
  assert simulate.read_body(response) == ""
  let id = admission(events)
  let assert Callback("keyed-target", _) = take(events)
  let assert Callback("keyed-resume", _) = take(events)
  finish(events, id)
}

pub fn target_policy_uses_both_the_configured_ceiling_and_live_book_test() -> Nil {
  use #(ceiling, narrow) <- list.each([
    #("other.example.invalid", False),
    #(host, True),
  ])
  let events = process.new_subject()
  let book = book()
  let context = context(book, ceiling, no_shell)
  let post =
    hub_post(events, fn(path, _, _, _, _) {
      assert path == "keyed-target"
      case narrow {
        True -> {
          let assert Ok(Nil) =
            hosts.start_with(book, name, Some([]), busy: Nil, start: fn(_) {
              Ok(Nil)
            })
          Nil
        }
        False -> Nil
      }
      Ok(#(200, [], <<host:utf8>>))
    })
  assert resume(context, post).status == 422
  let id = admission(events)
  let assert Callback("keyed-target", _) = take(events)
  finish(events, id)
}

pub fn a_failed_preflight_never_reaches_the_effect_or_retries_test() -> Nil {
  use #(reply, status) <- list.each([
    #(Ok(#(403, [], <<"ignored">>)), 422),
    #(Ok(#(503, [], <<"ignored">>)), 503),
    #(Ok(#(200, [], <<255>>)), 503),
    #(Ok(#(200, [], <<>>)), 503),
    #(Ok(#(200, [], <<"state.example.invalid\n">>)), 503),
    #(Error(ffi.HttpTimeout), 503),
  ])
  let events = process.new_subject()
  let post =
    hub_post(events, fn(path, _, _, _, _) {
      assert path == "keyed-target"
      reply
    })
  assert resume(context(book(), host, no_shell), post).status == status
  let id = admission(events)
  let assert Callback("keyed-target", _) = take(events)
  finish(events, id)
}

pub fn a_failed_effect_does_not_retry_test() -> Nil {
  use #(reply, status) <- list.each([
    #(Ok(#(403, [], <<"ignored">>)), 422),
    #(Ok(#(404, [], <<>>)), 422),
    #(Ok(#(503, [], <<>>)), 503),
    #(Ok(#(200, [], <<"not a keyed result">>)), 503),
    #(Ok(#(202, [], <<"unexpected body">>)), 503),
    #(Error(ffi.HttpBroken), 503),
  ])
  let events = process.new_subject()
  let post =
    hub_post(events, fn(path, _, _, _, _) {
      case path {
        "keyed-target" -> Ok(#(200, [], <<host:utf8>>))
        "keyed-resume" -> reply
        _ -> panic as "unexpected callback"
      }
    })
  assert resume(context(book(), host, no_shell), post).status == status
  let id = admission(events)
  let assert Callback("keyed-target", _) = take(events)
  let assert Callback("keyed-resume", _) = take(events)
  finish(events, id)
}

pub fn a_missing_resume_bookmark_never_reaches_admission_test() -> Nil {
  use fields <- list.each([
    [],
    [#("call_id", json.string(""))],
    [#("call_id", json.int(17))],
  ])
  let request =
    scoped("/keyed-resume")
    |> simulate.json_body(json.object(fields))
  let post = fn(_, _, _, _, _) { panic as "invalid body reached the hub" }
  assert router.handle_with(request, context(book(), host, no_shell), post).status
    == 422
}

pub fn resume_stops_on_a_refused_turn_admission_test() -> Nil {
  let seen = process.new_subject()
  let post = fn(url, _, _, _, _) {
    process.send(seen, url)
    Ok(#(403, [], <<>>))
  }
  assert resume(context(book(), host, no_shell), post).status == 401
  assert process.receive(seen, within: 0) == Ok(prefix <> "admit")
  assert process.receive(seen, within: 0) == Error(Nil)
}

pub fn a_plain_command_ignores_keyed_metadata_test() -> Nil {
  let events = process.new_subject()
  let context =
    context(book(), host, fn(text) {
      assert text == "synthetic plain command"
      process.send(events, Producer)
      sandbox.Output("synthetic output", 3, sandbox.Exited, sandbox.Cut)
    })
  let post =
    hub_post(events, fn(_, _, _, _, _) {
      panic as "plain command reached a keyed callback"
    })
  let response =
    scoped("/commands")
    |> simulate.json_body(
      json.object([
        #("command", json.string("synthetic plain command")),
        #("timeout_seconds", json.int(5)),
        #("call_id", json.int(17)),
      ]),
    )
    |> router.handle_with(context, post)
  assert response.status == 200
  assert simulate.read_body(response)
    == "{\"exit_code\":3,\"timed_out\":false,\"cut\":true,\"output\":\"synthetic output\"}"
  let id = admission(events)
  assert take(events) == Producer
  finish(events, id)
}
