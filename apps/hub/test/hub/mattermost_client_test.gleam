//// The real client of the REST API v4 against a synthetic server on this
//// computer: addresses, the token of the bot and the replies that it reads.

import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/process.{type Subject}
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/uri
import hub/context.{Context, Mattermost}
import hub/mattermost/inbox
import hub/mattermost/poller
import hub/mattermost/shared_inbox
import hub/mattermost_support
import mattermost
import mattermost_rooms as rooms
import mist

const posts =
  "{\"order\":[\"new\"],\"posts\":{
\"new\":{\"id\":\"new\",\"user_id\":\"ann\",\"message\":\"hi\",\"type\":\"\",\"create_at\":2,\"delete_at\":0,
  \"metadata\":{\"files\":[{\"id\":\"f1\",\"name\":\"a.csv\",\"size\":3}]}},
\"root\":{\"id\":\"root\",\"user_id\":\"ann\",\"message\":\"old\",\"type\":\"\",\"create_at\":1,\"delete_at\":0,\"metadata\":{}}}}"

fn serve(seen: Subject(String), run: fn(String) -> Nil) -> Nil {
  serve_with(seen, "/chat", fn(_) { #(403, "{}") }, run)
}

fn serve_with(
  seen: Subject(String),
  prefix: String,
  other: fn(String) -> #(Int, String),
  run: fn(String) -> Nil,
) -> Nil {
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
      "/chat/api/v4/files" -> #(201, "{\"file_infos\":[{\"id\":\"f2\"}]}")
      "/chat/api/v4/files/f1" -> #(200, "a;b")
      "/chat/api/v4/files/f3" -> #(404, "{}")
      path -> other(path)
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
  run("http://127.0.0.1:" <> int.to_string(at) <> prefix)
  process.unlink(server.pid)
  process.send_abnormal_exit(server.pid, "done")
}

/// The address of a thread is for the post: an upload takes the channel alone.
pub fn a_file_for_a_thread_is_uploaded_to_its_channel_test() -> Nil {
  let seen = process.new_subject()
  use url <- serve(seen)
  let api = mattermost.http(url, "bot-token")
  assert api.upload(rooms.address("c1", "root"), "a.csv", <<"1":utf8>>)
    == Ok(mattermost.Stored("f2"))
  let assert Ok(sent) = process.receive(seen, 5000)
  assert string.contains(sent, "channel_id=c1&filename=a.csv")
}

pub fn the_client_speaks_the_api_of_mattermost_test() -> Nil {
  let seen = process.new_subject()
  use url <- serve(seen)
  let api = mattermost.http(url, "bot-token")
  assert api.me() == Ok("bot")
  assert api.channels() == Ok([mattermost.Channel("c1", "D", "ann__bot", 7)])
  assert api.posts("c1", 5)
    == Ok([
      mattermost.Post("new", "ann", "hi", "", 2, 0, [
        mattermost.File("f1", "a.csv", 3),
      ]),
    ])
  assert api.send("c1", "answer", [mattermost.Stored("f2")]) == Ok(Nil)
  assert api.posts("../users", 0) |> result.is_error
  assert api.posts("c2", 0) == Error(mattermost.refused(403))
  assert mattermost.api_failure_to_string(mattermost.refused(403))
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
      <> "{\"channel_id\":\"c1\",\"message\":\"answer\",\"file_ids\":[\"f2\"]}",
    )
}

pub fn files_go_both_ways_test() -> Nil {
  let seen = process.new_subject()
  use url <- serve(seen)
  let api = mattermost.http(url, "bot-token")
  assert api.file("f1") == Ok(Some(<<"a;b":utf8>>))
  assert api.upload("c1", "a & b.csv", <<"1;2":utf8>>)
    == Ok(mattermost.Stored("f2"))
  // The bot may not have it, and asking again would not help.
  assert api.file("f3") == Ok(None)
  assert api.file("f4") == Ok(None)
  assert api.file("../users/me") |> result.is_error
  assert process.receive(seen, 0)
    == Ok("/chat/api/v4/files/f1  Bearer bot-token ")
  let assert Ok(sent) = process.receive(seen, 0)
  let assert Ok(#(address, body)) =
    string.split_once(sent, " Bearer bot-token ")
  assert body == "1;2"
  let assert Ok(#("/chat/api/v4/files", query)) =
    string.split_once(address, " ")
  assert uri.parse_query(query)
    == Ok([#("channel_id", "c1"), #("filename", "a & b.csv")])
}

const shared_channels =
  "[
  {\"id\":\"namedroom\",\"type\":\"O\",\"name\":\"roadmap\",\"display_name\":\"Road Map\",\"team_id\":\"engineering\",\"last_post_at\":0},
  {\"id\":\"slugroom\",\"type\":\"P\",\"name\":\"release\",\"display_name\":\"\",\"team_id\":\"engineering\",\"last_post_at\":0},
  {\"id\":\"unresolvedroom\",\"type\":\"P\",\"name\":\"unresolved\",\"display_name\":\"Unresolved\",\"team_id\":\"hidden\",\"last_post_at\":9000000000000},
  {\"id\":\"teamlessroom\",\"type\":\"O\",\"name\":\"town-square\",\"last_post_at\":0},
  {\"id\":\"directroom\",\"type\":\"D\",\"name\":\"ann__bot\",\"team_id\":\"directonly\",\"last_post_at\":0}
]"

fn sharing_reply(path: String, unresolved: String) -> #(Int, String) {
  let posts_path = "/share/api/v4/channels/" <> unresolved <> "/posts"
  case path {
    "/share/api/v4/users/me" -> #(200, "{\"id\":\"bot\",\"username\":\"bot\"}")
    "/share/api/v4/users/me/channels" -> #(
      200,
      string.replace(shared_channels, "unresolvedroom", unresolved),
    )
    "/share/api/v4/teams/engineering" -> #(
      200,
      "{\"display_name\":\"Engineering\"}",
    )
    "/share/api/v4/teams/hidden" -> #(404, "{}")
    path if path == posts_path -> #(200, "{\"order\":[],\"posts\":{}}")
    _ -> #(403, "{}")
  }
}

pub fn sharing_stores_room_labels_without_blocking_reads_test() -> Nil {
  use hub <- mattermost_support.hub
  let seen = process.new_subject()
  let unresolved = "unresolvedroom" <> int.to_string(int.random(1_000_000_000))
  use url <- serve_with(seen, "/share", sharing_reply(_, unresolved))
  let bot = Mattermost(store: hub.store, api: mattermost.http(url, "bot-token"))
  let context =
    Context(
      ..hub.context,
      chats: [bot],
      rooms: Some(rooms.mattermost(url, "bot-token")),
    )
  inbox.read(context, bot, fn() { True })
  assert mattermost_support.drain(seen)
    == [
      "/share/api/v4/users/me  Bearer bot-token ",
      "/share/api/v4/users/me/channels  Bearer bot-token ",
    ]
  let assert Ok(Nil) = rooms.set_sharing(hub.database, True)
  let assert Ok(Nil) =
    rooms.see(hub.database, mattermost.on_mattermost, [
      rooms.Listed(unresolved, "old", True),
    ])
  let assert Ok(True) = rooms.allow(hub.database, unresolved, None)
  shared_inbox.refresh(context, bot)
  poller.pass(context)
  let assert Ok(listed) = rooms.list(hub.database)
  let labels =
    list.filter_map(
      ["namedroom", "slugroom", unresolved, "teamlessroom", "directroom"],
      fn(id) {
        list.find(listed, fn(room) { room.id == id })
        |> result.map(fn(room) { #(room.name, room.private) })
      },
    )
  assert labels
    == [
      #("Road Map (Engineering)", False),
      #("release (Engineering)", True),
      #("Unresolved", True),
      #("town-square", False),
    ]
  let requests = mattermost_support.drain(seen)
  assert !list.any(requests, string.starts_with(
    _,
    "/share/api/v4/teams/directonly",
  ))
  assert mattermost.cursor(hub.store, unresolved) == Ok(9_000_000_000_000)
}
