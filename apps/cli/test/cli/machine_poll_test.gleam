//// How often the connector asks a hub that has nothing for it.

import cli/exit
import cli/machine
import gleam/bytes_tree
import gleam/erlang/process
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/list
import gleam/string
import mist

/// A hub that gives these claims in turn and then refuses the credential.
fn hub(claims: List(#(Int, String))) -> String {
  let left = process.new_subject()
  let port = process.new_subject()
  process.spawn(fn() {
    let own = process.new_subject()
    process.send(left, own)
    hand_out(claims, own)
  })
  let assert Ok(next) = process.receive(left, 1000)
  let assert Ok(_) =
    mist.new(fn(asked: request.Request(mist.Connection)) {
      let #(status, body) = case asked.path {
        "/api/v1/machine/claim" -> process.call(next, 1000, fn(to) { to })
        _ -> #(204, "")
      }
      response.new(status)
      |> response.set_body(mist.Bytes(bytes_tree.from_string(body)))
    })
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(at, _, _) { process.send(port, at) })
    |> mist.start
  let assert Ok(at) = process.receive(port, 5000)
  "http://127.0.0.1:" <> int.to_string(at)
}

fn hand_out(
  claims: List(#(Int, String)),
  asked: process.Subject(process.Subject(#(Int, String))),
) -> Nil {
  let to = process.receive_forever(asked)
  case claims {
    [] -> process.send(to, #(401, ""))
    [claim, ..rest] -> {
      process.send(to, claim)
      hand_out(rest, asked)
    }
  }
}

pub fn it_asks_every_second_only_in_the_minute_after_a_command_test() -> Nil {
  let none = #(204, "")
  let command =
    "{\"id\":\""
    <> string.repeat("a", 32)
    <> "\",\"command\":\"true\",\"confirm\":false}"
  let claims =
    list.flatten([[none, none, #(200, command)], list.repeat(none, 62)])
  let pauses = process.new_subject()
  let desk =
    machine.Desk(
      ask: fn(_, _) { panic as "no question" },
      show: fn(_) { Ok(Nil) },
      open: fn(milliseconds) {
        process.send(pauses, milliseconds)
        True
      },
      policies: [],
    )
  assert machine.serve(hub(claims), "machine_", desk) == exit.NotSignedIn
  let pauses =
    list.repeat(Nil, 64)
    |> list.filter_map(fn(_) { process.receive(pauses, 0) })
  let idle = [5000, 5000]
  assert pauses == list.flatten([idle, list.repeat(1000, 60), idle])
}
