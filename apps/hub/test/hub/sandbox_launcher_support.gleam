//// A launcher that only tells how sandboxes run or ended.

import gleam/bytes_tree
import gleam/erlang/process.{type Subject}
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/json.{type Json}
import gleam/option.{Some}
import gleam/string
import hub/context.{type Context, Context}
import hub/support
import mist

pub const token = "secret"

/// What a program in a sandbox could choose. It reaches no answer of the hub.
pub const marker = "kumonren-secret-marker"

/// The same hub with such a launcher. `asked` gets the name of each sandbox
/// that was asked about. `reply` makes the body of the answer.
pub fn with_launcher(
  context: Context,
  reply: fn(String) -> String,
  run: fn(Context, Subject(String)) -> a,
) -> a {
  let asked = process.new_subject()
  let ports = process.new_subject()
  let assert Ok(server) =
    mist.new(fn(received) {
      let authorized =
        request.get_header(received, "authorization") == Ok("Bearer " <> token)
      let #(status, body) = case authorized, request.path_segments(received) {
        True, ["v1", "sandboxes", name, "diagnostics"] -> {
          process.send(asked, name)
          #(200, reply(name))
        }
        _, _ -> #(404, "{}")
      }
      response.new(status)
      |> response.set_body(mist.Bytes(bytes_tree.from_string(body)))
    })
    |> mist.bind("127.0.0.1")
    |> mist.port(0)
    |> mist.after_start(fn(port, _, _) { process.send(ports, port) })
    |> mist.start
  let assert Ok(port) = process.receive(ports, 2000)
  let context = support.with_sandboxes(context)
  let assert Some(box) = context.sandbox
  let url = "http://127.0.0.1:" <> int.to_string(port)
  let answer =
    run(
      Context(
        ..context,
        sandbox: Some(context.Sandbox(..box, url:)),
        launcher_token: Some(token),
      ),
      asked,
    )
  process.unlink(server.pid)
  process.send_exit(server.pid)
  answer
}

/// A sandbox that was killed for its memory, with what a launcher must not
/// tell beside the fields that it may.
pub fn killed(_name: String) -> String {
  let extra = [
    #("message", json.string(marker)),
    #("output", json.string(marker)),
  ]
  let end = [
    #("reason", json.string("OOMKilled")),
    #("exit_code", json.int(137)),
    #("signal", json.null()),
    #("finished_at", json.string("2026-01-31T12:00:00Z")),
    ..extra
  ]
  object([
    #("state", json.string("broken")),
    #("recorded", json.bool(True)),
    #(
      "current",
      object([
        #("phase", json.string("Failed")),
        #("reason", json.null()),
        #("restarts", json.int(0)),
        #(
          "container",
          object([
            #("state", json.string("ended")),
            #("end", object(end)),
            ..extra
          ]),
        ),
        #("last_end", json.null()),
        ..extra
      ]),
    ),
    #("previous", json.null()),
    ..extra
  ])
  |> json.to_string
}

fn object(fields: List(#(String, Json))) -> Json {
  json.object(fields)
}

/// The same with a word where no such word may be.
pub fn talkative(name: String) -> String {
  string.replace(killed(name), "OOMKilled", "password is " <> marker)
}
