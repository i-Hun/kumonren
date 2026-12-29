//// A stand-in of the Bot API of Telegram on this computer. Like Telegram it
//// keeps each update until a later `getUpdates` asks from behind it, knows a
//// bot by the token in the address, and takes no message with a mark that it
//// was not asked to read.

import gleam/bit_array
import gleam/bytes_tree
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/http/request.{type Request}
import gleam/http/response.{type Response}
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/otp/actor
import gleam/result
import gleam/string
import gleam/time/timestamp
import mist

pub const token = "123456:stand-in"

pub const file_content = "a;b"

/// What the bot called: the method or the address of a file, and the body.
pub type Seen {
  Called(method: String, body: String)
}

pub type Stand {
  Stand(url: String, seen: Subject(Seen), updates: Subject(Waiting), date: Int)
}

pub const first_sent = 1000

pub type Waiting {
  /// A further update, its number and content.
  Written(id: Int, update: Json)
  /// Confirms all before `offset` and gives the rest.
  Asked(offset: Int, reply: Subject(List(Json)))
  Sent(reply: Subject(Int))
}

pub fn run(test_case: fn(Stand) -> Nil) -> Nil {
  let seen = process.new_subject()
  let port = process.new_subject()
  let #(seconds, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  let date = seconds + 120
  let assert Ok(store) =
    actor.new(#([], first_sent))
    |> actor.on_message(fn(state: #(List(#(Int, Json)), Int), message) {
      let #(kept, next) = state
      case message {
        Written(id:, update:) ->
          actor.continue(#(list.append(kept, [#(id, update)]), next))
        Asked(offset:, reply:) -> {
          let left = list.filter(kept, fn(one) { one.0 >= offset })
          process.send(reply, list.map(left, fn(one) { one.1 }))
          actor.continue(#(left, next))
        }
        Sent(reply) -> {
          process.send(reply, next)
          actor.continue(#(kept, next + 1))
        }
      }
    })
    |> actor.start
  let assert Ok(server) =
    mist.new(answer(_, seen, store.data, date))
    |> mist.bind("127.0.0.1")
    |> mist.port(0)
    |> mist.after_start(fn(at, _, _) { process.send(port, at) })
    |> mist.start
  let assert Ok(at) = process.receive(port, 5000)
  test_case(Stand(
    "http://127.0.0.1:" <> int.to_string(at),
    seen,
    store.data,
    date,
  ))
  process.unlink(server.pid)
  process.send_abnormal_exit(server.pid, "done")
}

fn answer(
  incoming: Request(mist.Connection),
  seen: Subject(Seen),
  updates: Subject(Waiting),
  date: Int,
) -> Response(mist.ResponseData) {
  let body = case mist.read_body(incoming, 100_000) {
    Ok(read) -> bit_array.to_string(read.body) |> result.unwrap("")
    Error(_) -> ""
  }
  case incoming.path {
    "/bot" <> rest ->
      case string.split_once(rest, "/") {
        Ok(#(given, method)) if given == token -> {
          process.send(seen, Called(method, body))
          method_answer(method, body, updates, date)
        }
        _ -> reply(401, "{\"ok\":false}")
      }
    "/file/bot" <> rest ->
      case rest == token <> "/documents/file_1.csv" {
        True -> reply(200, file_content)
        False -> reply(404, "{\"ok\":false}")
      }
    _ -> reply(404, "{\"ok\":false}")
  }
}

fn method_answer(
  method: String,
  body: String,
  updates: Subject(Waiting),
  date: Int,
) -> Response(mist.ResponseData) {
  case method {
    "getMe" ->
      ok(
        json.object([
          #("id", json.int(123_456)),
          #("is_bot", json.bool(True)),
          #("username", json.string("kumonren")),
        ]),
      )
    "getUpdates" -> {
      let assert Ok(offset) =
        json.parse(body, decode.at(["offset"], decode.int))
      let waiting = process.call(updates, 5000, Asked(offset, _))
      ok(json.preprocessed_array(waiting))
    }
    "getFile" ->
      case string.contains(body, "\"big\""), string.contains(body, "outside") {
        True, _ -> reply(400, "{\"ok\":false,\"description\":\"too big\"}")
        False, True -> found("documents/../../bot")
        False, False -> found("documents/file_1.csv")
      }
    "sendMessage" ->
      case string.contains(body, "parse_mode") {
        True -> reply(400, "{\"ok\":false}")
        False -> {
          let assert Ok(raw_room) =
            json.parse(body, decode.at(["chat_id"], decode.string))
          let assert Ok(room) = int.parse(raw_room)
          let assert Ok(text) =
            json.parse(body, decode.at(["text"], decode.string))
          ok(bot_message(room, process.call(updates, 5000, Sent), date, text))
        }
      }
    "sendDocument" -> ok(json.object([]))
    _ -> reply(404, "{\"ok\":false}")
  }
}

pub fn topic(id: Int) -> List(#(String, Json)) {
  [#("is_topic_message", json.bool(True)), #("message_thread_id", json.int(id))]
}

pub fn bot_message(room: Int, id: Int, date: Int, text: String) -> Json {
  json.object([
    #("chat", json.object([#("id", json.int(room))])),
    #("message_id", json.int(id)),
    #("date", json.int(date)),
    #("text", json.string(text)),
    #(
      "from",
      json.object([
        #("id", json.int(123_456)),
        #("is_bot", json.bool(True)),
        #("first_name", json.string("Kumonren")),
      ]),
    ),
  ])
}

fn found(path: String) -> Response(mist.ResponseData) {
  ok(json.object([#("file_path", json.string(path))]))
}

fn ok(found: Json) -> Response(mist.ResponseData) {
  reply(
    200,
    json.object([#("ok", json.bool(True)), #("result", found)])
      |> json.to_string,
  )
}

fn reply(status: Int, body: String) -> Response(mist.ResponseData) {
  response.new(status)
  |> response.set_body(mist.Bytes(bytes_tree.from_string(body)))
}
