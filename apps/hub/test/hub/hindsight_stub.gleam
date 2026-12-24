//// A stand-in for the server of Hindsight on this computer.

import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/process.{type Subject}
import gleam/http/request.{type Request}
import gleam/http/response
import gleam/int
import gleam/json
import gleam/string
import memory
import mist

/// It takes every document and finds these ids, whatever the question. The
/// bodies that it got go to `seen`.
pub fn finding(ids: List(String), seen: Subject(String)) -> memory.Engine {
  let results =
    json.array(ids, fn(id) { json.object([#("document_id", json.string(id))]) })
  answering(200, [#("success", json.bool(True)), #("results", results)], seen)
}

/// It refuses every call with this status.
pub fn refusing(status: Int) -> memory.Engine {
  answering(status, [], process.new_subject())
}

fn answering(
  status: Int,
  body: List(#(String, json.Json)),
  seen: Subject(String),
) -> memory.Engine {
  let port = process.new_subject()
  let answer = json.object(body) |> json.to_string |> bytes_tree.from_string
  let assert Ok(_) =
    mist.new(fn(received: Request(mist.Connection)) {
      let assert Ok(read) = mist.read_body(received, 1_000_000)
      let assert Ok(text) = bit_array.to_string(read.body)
      process.send(seen, text)
      response.new(status) |> response.set_body(mist.Bytes(answer))
    })
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let assert Ok(number) = process.receive(port, within: 5000)
  memory.hindsight(
    url: "http://127.0.0.1:" <> int.to_string(number),
    key: string.repeat("h", 32),
    timeout_ms: 2000,
  )
}
