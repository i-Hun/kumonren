//// A public file of the mattermost module, because `mattermost` is full:
//// buttons on Mattermost. Its server posts a press to the hub without a
//// signature, so each button carries a seal that only the hub can make. The
//// server shows the seal to nobody. The seal covers no account, so the hub
//// asks the server whose channel it is and whether the post is its own.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import mattermost.{
  type Api, type ApiFailure, type Failure, Api, Button, Channel, File, Post,
}
import mattermost/delivered
import mattermost/rest
import mattermost/surface
import pog

/// A press waits beside the posts of its channel: `<channel>:press`. The clock of
/// the hub is not that of the server, so the two have cursors of their own.
const waiting = ":press"

/// Why a call was not taken.
pub type NotTaken {
  /// Not a press of a button that this hub posted.
  NotOurs
  NotKept(Failure)
  /// The server did not say whose channel it is.
  Unchecked(ApiFailure)
}

/// The account that may press in this channel under this post: the other one of
/// a direct channel of the bot, and only under a post of the bot there. `None`
/// for any other channel or post.
pub type Origin =
  fn(String, String) -> Result(Option(String), ApiFailure)

/// Asks the server of the bot.
pub fn origin(url: String, token: String) -> Origin {
  let base = url <> "/api/v4"
  fn(channel, post) {
    case rest.identifier(channel), rest.identifier(post) {
      Ok(channel), Ok(post) -> {
        use me <- result.try(found(base <> "/users/me", token))
        use place <- result.try(found(base <> "/channels/" <> channel, token))
        use posted <- result.map(found(base <> "/posts/" <> post, token))
        case me, place, posted {
          Some(me), Some(place), Some(posted) ->
            partner_of(me, place, posted, channel)
          _, _, _ -> None
        }
      }
      _, _ -> Ok(None)
    }
  }
}

/// `None` if the server says that the bot cannot have it: a press that names
/// such a thing is not ours, and asking again would not help.
fn found(url: String, token: String) -> Result(Option(BitArray), ApiFailure) {
  case rest.get(url, token) {
    Ok(#(403, _, _)) | Ok(#(404, _, _)) -> Ok(None)
    reply -> rest.answer(reply) |> result.map(Some)
  }
}

/// The same from what the server answers for the bot, the channel and the post.
pub fn partner_of(
  me: BitArray,
  channel: BitArray,
  post: BitArray,
  channel_id: String,
) -> Option(String) {
  let id = decode.at(["id"], decode.string)
  let place = {
    use kind <- decode.field("type", decode.string)
    use name <- decode.field("name", decode.string)
    decode.success(#(kind, name))
  }
  let posted = {
    use user_id <- decode.field("user_id", decode.string)
    use channel_id <- decode.field("channel_id", decode.string)
    decode.success(#(user_id, channel_id))
  }
  case
    json.parse_bits(me, id),
    json.parse_bits(channel, place),
    json.parse_bits(post, posted)
  {
    Ok(me), Ok(#("D", name)), Ok(#(by, under))
      if by == me && under == channel_id
    -> mattermost.partner(name, bot: me) |> option.from_result
    _, _, _ -> None
  }
}

/// The bot of Mattermost with buttons, whose presses the server posts to
/// `address`. `url` and `token` are those of the bot.
pub fn with_buttons(
  api: Api,
  database: pog.Connection,
  url: String,
  token: String,
  address: String,
) -> Api {
  let base = url <> "/api/v4"
  Api(
    ..api,
    channels: fn() {
      use listed <- result.try(api.channels())
      use pressed <- result.try(delivered.listed(
        database,
        surface.Mattermost,
        "",
        Channel,
      )())
      case pressed {
        [] -> Ok(listed)
        _ -> {
          use me <- result.map(api.me())
          list.map(pressed, fn(channel) {
            Channel(..channel, name: channel.name <> me)
          })
          |> list.append(listed)
        }
      }
    },
    posts: fn(channel, since) {
      case string.ends_with(channel, waiting) {
        True ->
          delivered.posts(database, surface.Mattermost, Post, File)(
            channel,
            since,
          )
        False -> api.posts(channel, since)
      }
    },
    send: fn(channel, message, shown) {
      let channel = string.replace(channel, waiting, "")
      let actions =
        list.filter_map(shown, fn(one) {
          case one {
            Button(label:, value:) ->
              Ok(action(token, address, channel, label, value))
            mattermost.Stored(..) | mattermost.Held(..) -> Error(Nil)
          }
        })
      case actions {
        [] -> api.send(channel, message, shown)
        _ -> rest.send_actions(base, token, channel, message, actions)
      }
    },
  )
}

fn action(
  token: String,
  address: String,
  channel: String,
  label: String,
  value: String,
) -> json.Json {
  let seal = seal(token, channel, value)
  json.object([
    // Letters and digits only, and one for each button of a post.
    #("id", json.string(string.slice(seal, 0, 16))),
    #("type", json.string("button")),
    #("name", json.string(label)),
    #(
      "integration",
      json.object([
        #("url", json.string(address)),
        #(
          "context",
          json.object([
            #("value", json.string(value)),
            #("seal", json.string(seal)),
          ]),
        ),
      ]),
    ),
  ])
}

/// Keeps a press as a message of the person. A second one changes nothing.
pub fn receive(
  database: pog.Connection,
  token: String,
  origin: Origin,
  body: BitArray,
) -> Result(Nil, NotTaken) {
  let press = {
    use user_id <- decode.field("user_id", decode.string)
    use channel <- decode.field("channel_id", decode.string)
    use post <- decode.field("post_id", decode.string)
    use value <- decode.subfield(["context", "value"], decode.string)
    use given <- decode.subfield(["context", "seal"], decode.string)
    decode.success(#(user_id, channel, post, value, given))
  }
  use #(user_id, channel, post, value, given) <- result.try(
    json.parse_bits(body, press) |> result.replace_error(NotOurs),
  )
  let seal = seal(token, channel, value)
  case crypto.secure_compare(<<seal:utf8>>, <<given:utf8>>) {
    False -> Error(NotOurs)
    True -> {
      use seen <- result.try(
        origin(channel, post) |> result.map_error(Unchecked),
      )
      use <- bool.guard(seen != Some(user_id), Error(NotOurs))
      delivered.keep(
        database,
        surface.Mattermost,
        delivered.Kept(
          post_id: post <> "-" <> string.slice(seal, 0, 16),
          channel_id: channel <> waiting,
          user_id:,
          message: value,
          files: [],
        ),
        settle_ms: 0,
      )
      |> result.map_error(NotKept)
    }
  }
}

/// Of a button of this channel with this value.
pub fn seal(token: String, channel: String, value: String) -> String {
  crypto.hmac(<<"press\n", channel:utf8, "\n", value:utf8>>, crypto.Sha256, <<
    token:utf8,
  >>)
  |> bit_array.base16_encode
  |> string.lowercase
}
