//// A stand-in of the REST API of Mattermost on this computer: one direct
//// channel of the bot and a person. It keeps what was written there and tells
//// what the bot posted.

import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/process.{type Subject}
import gleam/http
import gleam/http/request.{type Request}
import gleam/http/response.{type Response}
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/otp/actor
import gleam/string
import gleam/time/timestamp
import hub/mattermost_support.{type Person}
import mist

pub const token = "bot-token"

pub type Stand {
  Stand(url: String, posted: Subject(String), written: Subject(Waiting))
}

pub type Waiting {
  Wrote(message: Json, id: String)
  Read(reply: Subject(List(#(String, Json))))
}

pub fn run(person: Person, test_case: fn(Stand) -> Nil) -> Nil {
  let posted = process.new_subject()
  let port = process.new_subject()
  let assert Ok(store) =
    actor.new([])
    |> actor.on_message(fn(kept: List(#(String, Json)), message) {
      case message {
        Wrote(message:, id:) ->
          actor.continue(list.append(kept, [#(id, message)]))
        Read(reply:) -> {
          process.send(reply, kept)
          actor.continue(kept)
        }
      }
    })
    |> actor.start
  let assert Ok(server) =
    mist.new(answer(_, person, store.data, posted))
    |> mist.bind("127.0.0.1")
    |> mist.port(0)
    |> mist.after_start(fn(at, _, _) { process.send(port, at) })
    |> mist.start
  let assert Ok(at) = process.receive(port, 5000)
  test_case(Stand("http://127.0.0.1:" <> int.to_string(at), posted, store.data))
  process.unlink(server.pid)
  process.send_abnormal_exit(server.pid, "shutdown")
  process.unlink(store.pid)
  process.send_abnormal_exit(store.pid, "shutdown")
}

/// The person writes this.
pub fn write(stand: Stand, person: Person, text: String) -> Nil {
  let post = mattermost_support.post(person, text)
  let message =
    json.object([
      #("id", json.string(post.id)),
      #("user_id", json.string(post.user_id)),
      #("message", json.string(post.message)),
      #("type", json.string("")),
      #("create_at", json.int(post.create_at)),
      #("delete_at", json.int(0)),
    ])
  process.send(stand.written, Wrote(message, post.id))
}

fn answer(
  request: Request(mist.Connection),
  person: Person,
  written: Subject(Waiting),
  posted: Subject(String),
) -> Response(mist.ResponseData) {
  let channel = person.channel.id
  let name = mattermost_support.bot <> "__" <> person.account
  let place = [
    #("id", json.string(channel)),
    #("type", json.string("D")),
    #("name", json.string(name)),
  ]
  let ok = fn(status, value: Json) {
    response.new(status)
    |> response.set_body(
      mist.Bytes(bytes_tree.from_string(json.to_string(value))),
    )
  }
  case request.method, string.split(request.path, "/") {
    http.Get, ["", "api", "v4", "users", "me"] ->
      ok(200, json.object([#("id", json.string(mattermost_support.bot))]))
    http.Get, ["", "api", "v4", "users", "me", "channels"] -> {
      // As after something new: the channel is read again.
      let #(seconds, nanoseconds) =
        timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
      let last = seconds * 1_000_000 + nanoseconds / 1000
      ok(
        200,
        json.preprocessed_array([
          json.object([#("last_post_at", json.int(last)), ..place]),
        ]),
      )
    }
    http.Get, ["", "api", "v4", "channels", id] if id == channel ->
      ok(200, json.object(place))
    http.Get, ["", "api", "v4", "channels", id, "posts"] if id == channel -> {
      let kept = process.call(written, 5000, Read)
      ok(
        200,
        json.object([
          #("order", json.array(list.map(kept, fn(one) { one.0 }), json.string)),
          #("posts", json.object(kept)),
        ]),
      )
    }
    // The card of a press: the bot posted it in that channel.
    http.Get, ["", "api", "v4", "posts", _] ->
      ok(
        200,
        json.object([
          #("user_id", json.string(mattermost_support.bot)),
          #("channel_id", json.string(channel)),
        ]),
      )
    http.Post, ["", "api", "v4", "posts"] -> {
      let assert Ok(read) = mist.read_body(request, 100_000)
      let assert Ok(body) = bit_array.to_string(read.body)
      process.send(posted, body)
      ok(201, json.object([#("id", json.string("card"))]))
    }
    _, _ -> ok(404, json.object([]))
  }
}
