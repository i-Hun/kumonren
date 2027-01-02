import gleam/bit_array
import gleam/bytes_tree
import gleam/dict
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/http.{Post}
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/json
import gleam/string
import mist

pub const token = "testtesttesttesttesttesttesttest"

pub type Event {
  Admit(id: String, action: String, proof: String)
  Finish(id: String)
  Withdraw(id: String, action: String, proof: String)
  Driver(action: String)
}

pub fn take(from: Subject(a)) -> a {
  let assert Ok(value) = process.receive(from, within: 2000)
  value
}

pub fn hub(events: Subject(Event), admit: Int, finish: Int) -> String {
  hub_that_withdraws(events, admit, finish, fn() { 204 })
}

pub fn hub_that_finishes(
  events: Subject(Event),
  finish: fn() -> Int,
) -> String {
  hub_serving(events, 204, finish, "", fn() { 204 })
}

pub fn hub_that_withdraws(
  events: Subject(Event),
  admit: Int,
  finish: Int,
  withdraw: fn() -> Int,
) -> String {
  hub_serving(events, admit, fn() { finish }, "", withdraw)
}

pub fn hub_answering(
  events: Subject(Event),
  admit: Int,
  finish: Int,
  admitted: String,
) -> String {
  hub_serving(events, admit, fn() { finish }, admitted, fn() { 204 })
}

fn hub_serving(
  events: Subject(Event),
  admit: Int,
  finish: fn() -> Int,
  admitted: String,
  withdraw: fn() -> Int,
) -> String {
  let port = process.new_subject()
  let handle = fn(received: request.Request(mist.Connection)) {
    let assert Ok(read) = mist.read_body(received, 2000)
    assert read.method == Post
    assert request.get_header(read, "authorization") == Ok("Bearer " <> token)
    assert request.get_header(read, "content-type") == Ok("application/json")
    assert request.get_header(read, "x-kumonren-protocol") == Ok("1")
    let assert Ok(body) =
      json.parse_bits(read.body, decode.dict(decode.string, decode.string))
    let assert Ok(id) = dict.get(body, "operation_id")
    assert id == string.lowercase(id)
    let assert Ok(bytes) = bit_array.base16_decode(id)
    assert bit_array.bit_size(bytes) == 128
    let status = case read.path {
      "/internal/v1/sandbox-operations/admit" -> {
        let #(action, proof) = proven(body, id)
        process.send(events, Admit(id, action, proof))
        admit
      }
      "/internal/v1/sandbox-operations/withdraw" -> {
        let #(action, proof) = proven(body, id)
        process.send(events, Withdraw(id, action, proof))
        withdraw()
      }
      "/internal/v1/sandbox-operations/finish" -> {
        assert body == dict.from_list([#("operation_id", id)])
        process.send(events, Finish(id))
        finish()
      }
      _ -> 404
    }
    let text = case status {
      200 -> admitted
      _ -> ""
    }
    response.new(status)
    |> response.set_body(mist.Bytes(bytes_tree.from_string(text)))
  }
  let assert Ok(_) =
    mist.new(handle)
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  "http://127.0.0.1:" <> int.to_string(take(port))
}

/// The action and the token of a request with exactly the right fields.
fn proven(body: dict.Dict(String, String), id: String) -> #(String, String) {
  let assert Ok(action) = dict.get(body, "action")
  let assert Ok(proof) = dict.get(body, "token")
  assert body
    == dict.from_list([
      #("operation_id", id),
      #("sandbox", "a-1"),
      #("action", action),
      #("turn_id", "turn-" <> proof),
      #("token", proof),
    ])
  #(action, proof)
}
