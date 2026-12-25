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
import mattermost/telegram/receive as telegram
import mattermost/whatsapp/receive as whatsapp
import pog

/// One frame of the Gateway of Discord.
pub fn discord_hear(
  db: pog.Connection,
  hosts: web.Hosts,
  token: String,
  from: Session,
  frame: String,
) -> Result(session.Heard, session.NotHeard) {
  use floor_ms <- result.try(
    restored.floor(db) |> result.map_error(session.NotKept),
  )
  session.hear(db, hosts, token, from, frame, floor_ms:)
}

/// The history of the channels of Discord that were written in before.
pub fn discord_catch_up(
  db: pog.Connection,
  hosts: web.Hosts,
  token: String,
) -> Result(List(catch_up.NotCaughtUp), Failure) {
  use floor_ms <- result.try(restored.floor(db))
  use channels <- result.map(posts.ask_again(db))
  catch_up.run(db, hosts, token, channels, floor_ms:)
}

/// One long poll of Telegram.
pub fn telegram_poll(
  db: pog.Connection,
  api: String,
  token: String,
  offset: Int,
  wait_seconds: Int,
) -> Result(Int, telegram.NotPolled) {
  use floor_ms <- result.try(
    restored.floor(db) |> result.map_error(telegram.NotKept),
  )
  // The times of Telegram are whole seconds.
  let floor_ms = floor_ms - 1000
  telegram.poll(db, api, token, offset:, wait_seconds:, floor_ms:)
}

/// A call of the webhook of WhatsApp. Its times are whole seconds too.
pub fn whatsapp_receive(
  db: pog.Connection,
  phone_id: String,
  body: BitArray,
) -> Result(Result(Nil, json.DecodeError), Failure) {
  use floor_ms <- result.try(restored.floor(db))
  whatsapp.receive(db, phone_id, body, floor_ms: floor_ms - 1000)
}
