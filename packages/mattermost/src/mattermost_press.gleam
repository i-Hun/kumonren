//// A public file of the mattermost module, because `mattermost` is full:
//// buttons on Mattermost. Its server posts a press to the hub without a
//// signature, so each button carries a seal that only the hub can make. The
//// server shows the seal to nobody.

import gleam/bit_array
import gleam/crypto
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/result
import gleam/string
import mattermost.{type Api, type Failure, Api, Button, Channel, File, Post}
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
    True ->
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

/// Of a button of this channel with this value.
pub fn seal(token: String, channel: String, value: String) -> String {
  crypto.hmac(<<"press\n", channel:utf8, "\n", value:utf8>>, crypto.Sha256, <<
    token:utf8,
  >>)
  |> bit_array.base16_encode
  |> string.lowercase
}
