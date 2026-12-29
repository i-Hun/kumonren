//// A stand-in of Slack on this computer: the Web API, the files and the
//// websocket of Socket Mode. It refuses a call without the token that Slack
//// asks for it.

import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/process.{type Subject}
import gleam/http/request.{type Request}
import gleam/http/response.{type Response}
import gleam/int
import gleam/json
import gleam/option.{Some}
import gleam/result
import gleam/string
import mist

pub const app_token = "xapp-stand-in"

pub const bot_token = "xoxb-stand-in"

pub const file_content = "a;b"

/// What the stand-in got.
pub type Seen {
  /// The address of a method or a file, its query and the body.
  Called(path: String, query: String, body: String)
  /// A websocket was opened; frames go out through it.
  Connected(Subject(String))
  /// What came back over a websocket.
  Acknowledged(String)
}

pub type Stand {
  Stand(url: String, seen: Subject(Seen))
}

pub fn run(test_case: fn(Stand) -> Nil) -> Nil {
  run_with_rooms(
    fn(_) { [#("channels", json.array([], json.string))] },
    fn(_) { [#("messages", json.array([], json.string))] },
    test_case,
  )
}

type Fixture =
  fn(String) -> List(#(String, json.Json))

pub fn run_with_rooms(
  channels: Fixture,
  replies: Fixture,
  test_case: fn(Stand) -> Nil,
) -> Nil {
  run_with_room_calls(
    fn(query) { #(200, ok(channels(query))) },
    fn(query) { #(200, ok(replies(query))) },
    test_case,
  )
}

type Reply =
  fn(String) -> #(Int, String)

pub fn run_with_room_calls(
  channels: Reply,
  replies: Reply,
  test_case: fn(Stand) -> Nil,
) -> Nil {
  let seen = process.new_subject()
  let port = process.new_subject()
  let handler = fn(incoming: Request(mist.Connection)) {
    case incoming.path {
      "/link" -> websocket(incoming, seen)
      _ -> answer(incoming, seen, channels, replies)
    }
  }
  let assert Ok(server) =
    mist.new(handler)
    |> mist.bind("127.0.0.1")
    |> mist.port(0)
    |> mist.after_start(fn(at, _, _) { process.send(port, at) })
    |> mist.start
  let assert Ok(at) = process.receive(port, 5000)
  test_case(Stand("http://127.0.0.1:" <> int.to_string(at), seen))
  process.unlink(server.pid)
  process.send_abnormal_exit(server.pid, "done")
}

fn websocket(
  incoming: Request(mist.Connection),
  seen: Subject(Seen),
) -> Response(mist.ResponseData) {
  mist.websocket(
    request: incoming,
    on_init: fn(_) {
      let frames = process.new_subject()
      process.send(seen, Connected(frames))
      #(Nil, Some(process.new_selector() |> process.select(frames)))
    },
    on_close: fn(_) { Nil },
    handler: fn(state, message, connection) {
      case message {
        mist.Custom(frame) -> {
          let _ = mist.send_text_frame(connection, frame)
          mist.continue(state)
        }
        mist.Text(text) -> {
          process.send(seen, Acknowledged(text))
          mist.continue(state)
        }
        mist.Closed | mist.Shutdown -> mist.stop()
        mist.Binary(_) -> mist.continue(state)
      }
    },
  )
}

fn answer(
  incoming: Request(mist.Connection),
  seen: Subject(Seen),
  channels: Reply,
  replies: Reply,
) -> Response(mist.ResponseData) {
  let body = case mist.read_body(incoming, 100_000) {
    Ok(read) -> bit_array.to_string(read.body) |> result.unwrap("")
    Error(_) -> ""
  }
  let query = option.unwrap(incoming.query, "")
  process.send(seen, Called(incoming.path, query, body))
  let token = case incoming.path {
    "/api/apps.connections.open" -> app_token
    _ -> bot_token
  }
  let allowed =
    request.get_header(incoming, "authorization") == Ok("Bearer " <> token)
  let base =
    "http://" <> result.unwrap(request.get_header(incoming, "host"), "no host")
  let #(status, reply) = case allowed, incoming.path {
    True, "/api/users.conversations" -> channels(query)
    True, "/api/conversations.replies" -> replies(query)
    _, _ -> #(200, usual_reply(allowed, incoming.path, query, base))
  }
  response.new(status)
  |> response.set_body(mist.Bytes(bytes_tree.from_string(reply)))
}

fn usual_reply(
  allowed: Bool,
  path: String,
  query: String,
  base: String,
) -> String {
  case allowed, path {
    False, _ -> "{\"ok\":false,\"error\":\"invalid_auth\"}"
    True, "/api/apps.connections.open" ->
      ok([
        #(
          "url",
          json.string(
            string.replace(base, "http://", "ws://") <> "/link?ticket=1",
          ),
        ),
      ])
    True, "/api/auth.test" -> ok([#("user_id", json.string("UBOT"))])
    True, "/api/files.info" -> {
      let address = case query {
        // Not where the files of Slack are, but it answers.
        "file=elsewhere" -> base <> "/other/f1"
        _ -> base <> "/files/f1"
      }
      case query {
        "file=gone" -> "{\"ok\":false,\"error\":\"file_not_found\"}"
        _ ->
          ok([
            #(
              "file",
              json.object([#("url_private_download", json.string(address))]),
            ),
          ])
      }
    }
    True, "/files/f1" | True, "/other/f1" -> file_content
    True, "/api/files.getUploadURLExternal" ->
      ok([
        #("upload_url", json.string(base <> "/files/upload")),
        #("file_id", json.string("F9")),
      ])
    True, "/api/chat.postMessage"
    | True, "/api/files.completeUploadExternal"
    | True, "/files/upload"
    -> ok([])
    True, _ -> "{\"ok\":false,\"error\":\"unknown_method\"}"
  }
}

fn ok(fields: List(#(String, json.Json))) -> String {
  json.object([#("ok", json.bool(True)), ..fields]) |> json.to_string
}
