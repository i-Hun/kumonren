//// A stand-in for the server of Hindsight on this computer.

import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/process.{type Subject}
import gleam/http.{type Method}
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
  use body <- answering
  process.send(seen, body)
  #(200, taken(ids))
}

/// It takes so long for every call. A message goes to `asked` when one begins.
pub fn slow(ms: Int, asked: Subject(String)) -> memory.Engine {
  use body <- answering
  process.send(asked, body)
  process.sleep(ms)
  #(200, taken([]))
}

/// It takes no batch with this text in it.
pub fn refusing_text(text: String) -> memory.Engine {
  use body <- answering
  case string.contains(body, text) {
    True -> #(422, [])
    False -> #(200, taken([]))
  }
}

pub fn taken(ids: List(String)) -> List(#(String, json.Json)) {
  let results =
    json.array(ids, fn(id) { json.object([#("document_id", json.string(id))]) })
  [#("success", json.bool(True)), #("results", results)]
}

/// It refuses every call with this status.
pub fn refusing(status: Int) -> memory.Engine {
  use _ <- answering
  #(status, [])
}

fn answering(
  answer: fn(String) -> #(Int, List(#(String, json.Json))),
) -> memory.Engine {
  memory.hindsight(
    url: serve(fn(_, _, text) { answer(text) }),
    key: string.repeat("h", 32),
    timeout_ms: 2000,
  )
}

pub fn serve(
  answer: fn(Method, String, String) -> #(Int, List(#(String, json.Json))),
) -> String {
  let port = process.new_subject()
  let assert Ok(_) =
    mist.new(fn(received: Request(mist.Connection)) {
      let assert Ok(read) = mist.read_body(received, 1_000_000)
      let assert Ok(text) = bit_array.to_string(read.body)
      let #(status, fields) = answer(received.method, received.path, text)
      let body = json.object(fields) |> json.to_string
      response.new(status)
      |> response.set_body(mist.Bytes(bytes_tree.from_string(body)))
    })
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let assert Ok(number) = process.receive(port, within: 5000)
  "http://127.0.0.1:" <> int.to_string(number)
}
