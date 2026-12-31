//// What keeps the messages that a chat delivers, from no earlier than a
//// restore: a restored installation reads nothing that was written before it.

import gleam/json
import gleam/result
import mattermost/discord/catch_up
import mattermost/discord/session.{type Session}
import mattermost/discord/web
import mattermost/ports.{type Failure}
import mattermost/posts/postgres as posts
import mattermost/restored/postgres as restored
import mattermost/surface
import mattermost/telegram/receive as telegram
import mattermost/whatsapp/receive as whatsapp
import pog

/// One frame of the Gateway of Discord.
pub fn discord_hear(
  database: pog.Connection,
  hosts: web.Hosts,
  token: String,
  from: Session,
  frame: String,
) -> Result(session.Heard, session.NotHeard) {
  use floor_ms <- result.try(
    restored.floor(database) |> result.map_error(session.NotKept),
  )
  session.hear(database, hosts, token, from, frame, floor_ms:)
}

/// The history of the channels of Discord that were written in before.
pub fn discord_catch_up(
  database: pog.Connection,
  hosts: web.Hosts,
  token: String,
) -> Result(List(catch_up.NotCaughtUp), Failure) {
  use floor_ms <- result.try(restored.floor(database))
  use channels <- result.map(
    posts.ask_again(ports.Store(database, surface.conversation(surface.Discord))),
  )
  catch_up.run(database, hosts, token, channels, floor_ms:)
}

/// One long poll of Telegram.
pub fn telegram_poll(
  database: pog.Connection,
  api: String,
  token: String,
  offset: Int,
  wait_seconds: Int,
) -> Result(Int, telegram.NotPolled) {
  use floor_ms <- result.try(
    restored.floor(database) |> result.map_error(telegram.NotKept),
  )
  // The times of Telegram are whole seconds.
  let floor_ms = floor_ms - 1000
  telegram.poll(database, api, token, offset:, wait_seconds:, floor_ms:)
}

/// A call of the webhook of WhatsApp. Its times are whole seconds too.
pub fn whatsapp_receive(
  database: pog.Connection,
  phone_id: String,
  body: BitArray,
) -> Result(Result(Nil, json.DecodeError), Failure) {
  use floor_ms <- result.try(restored.floor(database))
  whatsapp.receive(database, phone_id, body, floor_ms: floor_ms - 1000)
}
