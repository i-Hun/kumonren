//// A loopback HTTP receiver for trace transport tests.

import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/atom
import gleam/erlang/process.{type Subject}
import gleam/http.{type Method}
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/list
import mist

pub type Received {
  Received(
    method: Method,
    path: String,
    headers: List(#(String, String)),
    body: String,
  )
}

pub type Reply {
  Reply(status: Int, headers: List(#(String, String)), body: String)
}

pub fn with_receiver(
  reply: fn(Received) -> Reply,
  run: fn(String, Subject(Received)) -> a,
) -> a {
  let ports = process.new_subject()
  let requests = process.new_subject()
  let handler = fn(incoming: request.Request(mist.Connection)) {
    let assert Ok(read) = mist.read_body(incoming, 100_000)
    let assert Ok(body) = bit_array.to_string(read.body)
    let received =
      Received(incoming.method, incoming.path, incoming.headers, body)
    process.send(requests, received)
    let Reply(status, headers, body) = reply(received)
    response.new(status)
    |> response.set_body(mist.Bytes(bytes_tree.from_string(body)))
    |> list.fold(headers, _, fn(response, header) {
      response.set_header(response, header.0, header.1)
    })
  }
  let assert Ok(server) =
    mist.new(handler)
    |> mist.bind("127.0.0.1")
    |> mist.port(0)
    |> mist.after_start(fn(port, _, _) { process.send(ports, port) })
    |> mist.start
  let assert Ok(port) = process.receive(ports, within: 1000)
  let outcome = run("http://127.0.0.1:" <> int.to_string(port), requests)
  process.unlink(server.pid)
  process.send_abnormal_exit(server.pid, atom.create("shutdown"))
  outcome
}

pub fn json_reply(body: String) -> Reply {
  Reply(200, [#("content-type", "application/json")], body)
}
