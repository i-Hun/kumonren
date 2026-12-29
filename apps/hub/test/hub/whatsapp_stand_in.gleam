//// A stand-in of the Cloud API of WhatsApp on this computer. Like Meta it takes
//// no call without the token and gives the address of a file before its content.

import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/process.{type Subject}
import gleam/http/request.{type Request}
import gleam/http/response.{type Response}
import gleam/int
import gleam/json
import gleam/list
import gleam/result
import gleam/string
import mist

pub const token = "stand-in-token"

pub const phone_id = "1555000111"

pub const file_content = "a;b"

/// What the bot called: the path and the body.
pub type Seen {
  Called(path: String, body: String)
}

pub type Stand {
  Stand(url: String, seen: Subject(Seen))
}

pub fn run(test_case: fn(Stand) -> Nil) -> Nil {
  let seen = process.new_subject()
  let port = process.new_subject()
  let assert Ok(server) =
    mist.new(answer(_, seen))
    |> mist.bind("127.0.0.1")
    |> mist.port(0)
    |> mist.after_start(fn(at, _, _) { process.send(port, at) })
    |> mist.start
  let assert Ok(at) = process.receive(port, 5000)
  test_case(Stand("http://127.0.0.1:" <> int.to_string(at), seen))
  process.unlink(server.pid)
  process.send_abnormal_exit(server.pid, "done")
}

fn answer(
  incoming: Request(mist.Connection),
  seen: Subject(Seen),
) -> Response(mist.ResponseData) {
  let body = case mist.read_body(incoming, 100_000) {
    Ok(read) -> bit_array.to_string(read.body) |> result.unwrap("")
    Error(_) -> ""
  }
  case list.key_find(incoming.headers, "authorization") {
    Ok(given) if given == "Bearer " <> token -> {
      process.send(seen, Called(incoming.path, body))
      let host = list.key_find(incoming.headers, "host") |> result.unwrap("")
      // Meta refuses a template that it did not approve.
      case string.contains(body, "\"name\":\"unapproved\"") {
        True -> reply(400, "{}")
        False -> route(incoming.path, "http://" <> host <> "/files/")
      }
    }
    _ -> reply(401, "{}")
  }
}

/// A file of a message is its media id, then the address, then the content.
fn route(path: String, files: String) -> Response(mist.ResponseData) {
  case path {
    "/100" -> found(files <> "report.csv", 3)
    // Larger than the bot takes.
    "/200" -> found(files <> "report.csv", 11_000_000)
    // An address that the token must not go to.
    "/300" -> found("http://elsewhere.invalid/report.csv", 3)
    "/files/report.csv" -> reply(200, file_content)
    _ ->
      case path {
        "/" <> rest if rest == phone_id <> "/messages" -> reply(200, "{}")
        "/" <> rest if rest == phone_id <> "/media" ->
          reply(200, "{\"id\":\"M1\"}")
        _ -> reply(404, "{}")
      }
  }
}

fn found(url: String, size: Int) -> Response(mist.ResponseData) {
  json.object([#("url", json.string(url)), #("file_size", json.int(size))])
  |> json.to_string
  |> reply(200, _)
}

fn reply(status: Int, body: String) -> Response(mist.ResponseData) {
  response.new(status)
  |> response.set_body(mist.Bytes(bytes_tree.from_string(body)))
}
