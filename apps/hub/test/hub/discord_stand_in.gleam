//// A stand-in of Discord on this computer: the Gateway, the API and the files.
//// It refuses a call without the token of the bot.

import gleam/bit_array
import gleam/bytes_tree
import gleam/dict.{type Dict}
import gleam/erlang/process.{type Subject}
import gleam/http
import gleam/http/request.{type Request}
import gleam/http/response.{type Response}
import gleam/int
import gleam/json.{type Json}
import gleam/option.{Some}
import gleam/otp/actor
import gleam/result
import gleam/string
import mist

pub const token = "stand.in.token"

pub const file_content = "a;b"

/// What the stand-in got.
pub type Seen {
  /// The address of a call of the API or of a file, its query and the body.
  Called(method: String, path: String, query: String, body: String)
  /// A websocket was opened; frames go out through it.
  Connected(Subject(Out))
  /// What came over a websocket, beats left out.
  Heard(String)
  /// A beat.
  Beaten(String)
}

pub type Out {
  Frame(String)
  Close
}

pub type Stand {
  Stand(
    url: String,
    seen: Subject(Seen),
    store: Subject(Ask),
    /// How often the websocket asks for a beat.
    every_ms: Int,
  )
}

/// What the stand-in keeps between calls.
pub type Ask {
  /// The history of a channel, as the JSON of a list.
  History(channel: String, messages: String)
  /// No beat is answered from now on.
  Mute
  AskHistory(channel: String, reply: Subject(String))
  AskMuted(reply: Subject(Bool))
  /// Whether this call was made before.
  Again(call: String, reply: Subject(Bool))
}

type Kept {
  Kept(history: Dict(String, String), muted: Bool, calls: Dict(String, Nil))
}

pub fn run(every_ms: Int, test_case: fn(Stand) -> Nil) -> Nil {
  let seen = process.new_subject()
  let port = process.new_subject()
  let assert Ok(started) =
    actor.new(Kept(dict.new(), False, dict.new()))
    |> actor.on_message(keep)
    |> actor.start
  let store = started.data
  let handler = fn(incoming: Request(mist.Connection)) {
    case incoming.path {
      "/link/" -> websocket(incoming, seen, store, every_ms)
      _ -> answer(incoming, seen, store)
    }
  }
  let assert Ok(server) =
    mist.new(handler)
    |> mist.bind("127.0.0.1")
    |> mist.port(0)
    |> mist.after_start(fn(at, _, _) { process.send(port, at) })
    |> mist.start
  let assert Ok(at) = process.receive(port, 5000)
  test_case(Stand(
    "http://127.0.0.1:" <> int.to_string(at),
    seen,
    store,
    every_ms,
  ))
  process.unlink(server.pid)
  process.send_abnormal_exit(server.pid, "done")
}

fn keep(kept: Kept, ask: Ask) -> actor.Next(Kept, Ask) {
  case ask {
    History(channel:, messages:) ->
      actor.continue(
        Kept(..kept, history: dict.insert(kept.history, channel, messages)),
      )
    Mute -> actor.continue(Kept(..kept, muted: True))
    AskHistory(channel:, reply:) -> {
      process.send(
        reply,
        dict.get(kept.history, channel) |> result.unwrap("[]"),
      )
      actor.continue(kept)
    }
    AskMuted(reply:) -> {
      process.send(reply, kept.muted)
      actor.continue(kept)
    }
    Again(call:, reply:) -> {
      process.send(reply, dict.has_key(kept.calls, call))
      actor.continue(Kept(..kept, calls: dict.insert(kept.calls, call, Nil)))
    }
  }
}

fn frame(op: Int, data: Json) -> String {
  json.object([#("op", json.int(op)), #("d", data)]) |> json.to_string
}

fn websocket(
  incoming: Request(mist.Connection),
  seen: Subject(Seen),
  store: Subject(Ask),
  every_ms: Int,
) -> Response(mist.ResponseData) {
  let query = option.unwrap(incoming.query, "")
  mist.websocket(
    request: incoming,
    on_init: fn(_) {
      let frames = process.new_subject()
      process.send(seen, Called("GET", incoming.path, query, ""))
      process.send(seen, Connected(frames))
      process.send(
        frames,
        Frame(frame(
          10,
          json.object([#("heartbeat_interval", json.int(every_ms))]),
        )),
      )
      #(Nil, Some(process.new_selector() |> process.select(frames)))
    },
    on_close: fn(_) { Nil },
    handler: fn(state, message, connection) {
      case message {
        mist.Custom(Frame(text)) -> {
          let _ = mist.send_text_frame(connection, text)
          mist.continue(state)
        }
        mist.Custom(Close) -> mist.stop()
        mist.Text(text) -> {
          case string.contains(text, "\"op\":1,") {
            True -> {
              process.send(seen, Beaten(text))
              case process.call(store, 1000, AskMuted) {
                True -> Nil
                False -> {
                  let _ =
                    mist.send_text_frame(connection, frame(11, json.null()))
                  Nil
                }
              }
            }
            False -> process.send(seen, Heard(text))
          }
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
  store: Subject(Ask),
) -> Response(mist.ResponseData) {
  let body = case mist.read_body(incoming, 100_000) {
    Ok(read) -> bit_array.to_string(read.body) |> result.unwrap("")
    Error(_) -> ""
  }
  let method = string.uppercase(http.method_to_string(incoming.method))
  let query = option.unwrap(incoming.query, "")
  process.send(seen, Called(method, incoming.path, query, body))
  let base =
    "http://" <> result.unwrap(request.get_header(incoming, "host"), "no host")
  let authorization = request.get_header(incoming, "authorization")
  let as_bot = authorization == Ok("Bot " <> token)
  case method, request.path_segments(incoming) {
    // The address of a file is signed and takes no token.
    "GET", ["files", _] | "GET", ["other", _] ->
      case authorization {
        Error(Nil) -> reply(200, file_content)
        Ok(_) -> reply(400, "a token in a file address")
      }
    _, _ if !as_bot -> reply(401, "{}")
    "GET", ["api", "gateway", "bot"] ->
      reply(
        200,
        json.to_string(
          json.object([
            #(
              "url",
              json.string(string.replace(base, "http://", "ws://") <> "/link"),
            ),
          ]),
        ),
      )
    "GET", ["api", "channels", channel, "messages"] ->
      reply(200, process.call(store, 1000, AskHistory(channel, _)))
    "GET", ["api", "channels", _, "messages", "404000"] -> reply(404, "{}")
    "GET", ["api", "channels", _, "messages", _] ->
      reply(200, attachments(base))
    "POST", ["api", "channels", channel, "messages"] -> {
      let slow =
        string.contains(body, "slow down")
        && !process.call(store, 1000, Again(channel <> body, _))
      case slow {
        True -> reply(429, "{\"retry_after\":0.05}")
        False -> reply(200, "{\"id\":\"1\"}")
      }
    }
    _, _ -> reply(404, "{}")
  }
}

fn attachments(base: String) -> String {
  let file = fn(id, folder) {
    json.object([
      #("id", json.string(id)),
      #("url", json.string(base <> folder <> id)),
    ])
  }
  json.object([
    #(
      "attachments",
      json.preprocessed_array([file("7", "/files/"), file("8", "/other/")]),
    ),
  ])
  |> json.to_string
}

fn reply(status: Int, body: String) -> Response(mist.ResponseData) {
  response.new(status)
  |> response.set_body(mist.Bytes(bytes_tree.from_string(body)))
}
