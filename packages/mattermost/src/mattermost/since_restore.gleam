//// What Telegram and WhatsApp bring in, without what was written before the
//// last restore. Their times are whole seconds.

import gleam/json
import gleam/result
import mattermost/ports.{type Failure}
import mattermost/restored/postgres as restored
import mattermost/telegram/receive as telegram
import mattermost/whatsapp/receive as whatsapp
import pog

/// A poll of Telegram.
pub fn telegram_poll(
  db: pog.Connection,
  api api: String,
  token token: String,
  offset offset: Int,
  wait_seconds wait_seconds: Int,
) -> Result(Int, telegram.NotPolled) {
  use floor_ms <- result.try(
    restored.floor(db) |> result.map_error(telegram.NotKept),
  )
  telegram.poll(
    db,
    api,
    token,
    offset:,
    wait_seconds:,
    floor_ms: floor_ms - 1000,
  )
}

/// A call of the webhook of WhatsApp.
pub fn whatsapp_receive(
  db: pog.Connection,
  phone_id: String,
  body: BitArray,
) -> Result(Result(Nil, json.DecodeError), Failure) {
  use floor_ms <- result.try(restored.floor(db))
  whatsapp.receive(db, phone_id, body, floor_ms: floor_ms - 1000)
}
