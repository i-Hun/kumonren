//// The authenticated read-only Mattermost and Calls APIs. Events never grant
//// membership: only a successful snapshot with known account types can do so.

import ffi
import gleam/bit_array
import gleam/bool
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/result
import gleam/string
import hub/mattermost/calls/policy.{type Participant, Participant}

pub type Server {
  Server(url: String, token: String)
}

pub type Unavailable {
  Unavailable
}

pub type Roster {
  Roster(
    call: String,
    start_ms: Int,
    participants: List(Participant),
    members: List(String),
  )
}

pub fn bot_id(server: Server) -> Result(String, Unavailable) {
  let decoder = {
    use id <- decode.field("id", id_decoder())
    use bot <- decode.optional_field("is_bot", False, decode.bool)
    case bot {
      True -> decode.success(id)
      False -> decode.failure(id, "bot account")
    }
  }
  get(server, "/api/v4/users/me", decoder)
}

pub fn roster(
  server: Server,
  room: String,
  bot: String,
) -> Result(Roster, Unavailable) {
  use <- bool.guard(!valid_id(room) || !valid_id(bot), Error(Unavailable))
  let decoder = {
    use channel <- decode.field("channel_id", id_decoder())
    use call <- decode.subfield(["call", "id"], id_decoder())
    use start_ms <- decode.subfield(["call", "start_at"], decode.int)
    use members <- decode.subfield(["call", "sessions"], decode.list(session()))
    decode.success(#(channel, call, start_ms, members))
  }
  use #(channel, call, start_ms, members) <- result.try(get(
    server,
    "/plugins/com.mattermost.calls/" <> room,
    decoder,
  ))
  let ids = list.unique(list.map(members, fn(member) { member.1 }))
  let sessions = list.map(members, fn(member) { member.0 })
  use <- bool.guard(
    channel != room
      || start_ms <= 0
      || list.length(members) > 32
      || list.length(list.unique(sessions)) != list.length(sessions),
    Error(Unavailable),
  )
  let all = list.unique([bot, ..ids])
  use in_channel <- result.try(post_ids(
    server,
    "/api/v4/channels/" <> room <> "/members/ids",
    all,
    decode.at(["user_id"], id_decoder()),
  ))
  use <- bool.guard(!list.contains(in_channel, bot), Error(Unavailable))
  use accounts <- result.try(post_ids(
    server,
    "/api/v4/users/ids",
    all,
    account(),
  ))
  use participants <- result.map(
    list.try_map(members, fn(member) {
      let #(session, user) = member
      use #(_, human) <- result.map(
        list.find(accounts, fn(account) { account.0 == user })
        |> result.replace_error(Unavailable),
      )
      Participant(session, user, human && user != bot)
    }),
  )
  Roster(call, start_ms, participants, in_channel)
}

fn account() -> decode.Decoder(#(String, Bool)) {
  use id <- decode.field("id", id_decoder())
  use bot <- decode.optional_field("is_bot", False, decode.bool)
  use deleted <- decode.field("delete_at", decode.int)
  decode.success(#(id, !bot && deleted == 0))
}

fn session() -> decode.Decoder(#(String, String)) {
  use session <- decode.field("session_id", id_decoder())
  use user <- decode.field("user_id", id_decoder())
  decode.success(#(session, user))
}

fn id_decoder() -> decode.Decoder(String) {
  use id <- decode.then(decode.string)
  case valid_id(id) {
    True -> decode.success(id)
    False -> decode.failure(id, "Mattermost identifier")
  }
}

pub fn valid_id(id: String) -> Bool {
  string.length(id) == 26
  && list.all(string.to_graphemes(id), fn(letter) {
    string.contains("abcdefghijklmnopqrstuvwxyz0123456789", letter)
  })
}

fn get(
  server: Server,
  path: String,
  decoder: decode.Decoder(a),
) -> Result(a, Unavailable) {
  request(server, path, ffi.HttpGet, decoder)
}

fn post_ids(
  server: Server,
  path: String,
  ids: List(String),
  decoder: decode.Decoder(a),
) -> Result(List(a), Unavailable) {
  let body =
    json.array(ids, json.string) |> json.to_string |> bit_array.from_string
  request(
    server,
    path,
    ffi.HttpPost("application/json", body),
    decode.list(decoder),
  )
}

fn request(
  server: Server,
  path: String,
  method: ffi.HttpMethod,
  decoder: decode.Decoder(a),
) -> Result(a, Unavailable) {
  let response =
    ffi.http_request(
      method,
      url: server.url <> path,
      headers: [#("authorization", "Bearer " <> server.token)],
      timeout_ms: 1500,
    )
  case response {
    Ok(#(200, _, body)) -> {
      use <- bool.guard(bit_array.byte_size(body) > 256_000, Error(Unavailable))
      json.parse_bits(body, decoder) |> result.replace_error(Unavailable)
    }
    _ -> Error(Unavailable)
  }
}
