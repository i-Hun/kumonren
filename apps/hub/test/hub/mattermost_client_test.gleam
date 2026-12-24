//// The real client of the REST API v4 against a synthetic server on this
//// computer: addresses, the token of the bot and the replies that it reads.

import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/process.{type Subject}
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/option
import gleam/result
import mattermost
import mist

const posts =
  "{\"order\":[\"new\"],\"posts\":{
\"new\":{\"id\":\"new\",\"user_id\":\"ann\",\"message\":\"hi\",\"type\":\"\",\"create_at\":2,\"delete_at\":0},
\"root\":{\"id\":\"root\",\"user_id\":\"ann\",\"message\":\"old\",\"type\":\"\",\"create_at\":1,\"delete_at\":0}}}"

fn serve(seen: Subject(String), run: fn(String) -> Nil) -> Nil {
  let port = process.new_subject()
  let handler = fn(incoming: request.Request(mist.Connection)) {
    let body = case mist.read_body(incoming, 10_000) {
      Ok(read) -> bit_array.to_string(read.body) |> result.unwrap("")
      Error(_) -> ""
    }
    process.send(
      seen,
      incoming.path
        <> " "
        <> option.unwrap(incoming.query, "")
        <> " "
        <> result.unwrap(request.get_header(incoming, "authorization"), "")
        <> " "
        <> body,
    )
    let #(status, reply) = case incoming.path {
      "/chat/api/v4/users/me" -> #(200, "{\"id\":\"bot\"}")
      "/chat/api/v4/users/me/channels" -> #(
        200,
        "[{\"id\":\"c1\",\"type\":\"D\",\"name\":\"ann__bot\",\"last_post_at\":7}]",
      )
      "/chat/api/v4/channels/c1/posts" -> #(200, posts)
      "/chat/api/v4/posts" -> #(201, "{}")
      _ -> #(403, "{}")
    }
    response.new(status)
    |> response.set_body(mist.Bytes(bytes_tree.from_string(reply)))
  }
  let assert Ok(server) =
    mist.new(handler)
    |> mist.bind("127.0.0.1")
    |> mist.port(0)
    |> mist.after_start(fn(at, _, _) { process.send(port, at) })
    |> mist.start
  let assert Ok(at) = process.receive(port, 5000)
  run("http://127.0.0.1:" <> int.to_string(at) <> "/chat")
  process.unlink(server.pid)
  process.send_abnormal_exit(server.pid, "done")
}

pub fn the_client_speaks_the_api_of_mattermost_test() -> Nil {
  let seen = process.new_subject()
  use url <- serve(seen)
  let api = mattermost.http(url, "bot-token")
  assert api.me() == Ok("bot")
  assert api.channels() == Ok([mattermost.Channel("c1", "D", "ann__bot", 7)])
  assert api.posts("c1", 5)
    == Ok([mattermost.Post("new", "ann", "hi", "", 2, 0)])
  assert api.send("c1", "answer") == Ok(Nil)
  assert api.posts("../users", 0) |> result.is_error
  assert api.posts("c2", 0) == Error(mattermost.Refused(403))
  assert mattermost.api_failure_to_string(mattermost.Refused(403))
    == "status 403"
  let auth = " Bearer bot-token "
  assert process.receive(seen, 0) == Ok("/chat/api/v4/users/me " <> auth)
  assert process.receive(seen, 0)
    == Ok("/chat/api/v4/users/me/channels " <> auth)
  assert process.receive(seen, 0)
    == Ok("/chat/api/v4/channels/c1/posts since=5" <> auth)
  assert process.receive(seen, 0)
    == Ok(
      "/chat/api/v4/posts "
      <> auth
      <> "{\"channel_id\":\"c1\",\"message\":\"answer\"}",
    )
}
