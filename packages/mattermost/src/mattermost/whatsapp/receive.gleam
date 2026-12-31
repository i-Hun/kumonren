//// Slice: one call of the webhook. A call counts only with the signature of the
//// app over its bytes, and what it brings is kept before Meta hears that it
//// arrived.

import gleam/bit_array
import gleam/crypto
import gleam/int
import gleam/json
import gleam/list
import gleam/result
import gleam/string
import mattermost/delivered
import mattermost/ports.{type Failure}
import mattermost/surface
import mattermost/whatsapp/chats
import mattermost/whatsapp/update
import pog

/// Whether `header` of `X-Hub-Signature-256` is that of these bytes.
pub fn signed(app_secret: String, body: BitArray, header: String) -> Bool {
  case header {
    "sha256=" <> digest -> {
      let expected =
        crypto.hmac(body, crypto.Sha256, bit_array.from_string(app_secret))
        |> bit_array.base16_encode
        |> string.lowercase
      crypto.secure_compare(<<expected:utf8>>, <<digest:utf8>>)
    }
    _ -> False
  }
}

/// Keeps what the body says of the number `phone_id`. A message written before
/// `floor_ms` is not taken. The inner error is a body that cannot be read, so
/// that sending it again would not help; after the outer one it would.
pub fn receive(
  database: pog.Connection,
  phone_id: String,
  body: BitArray,
  floor_ms floor_ms: Int,
) -> Result(Result(Nil, json.DecodeError), Failure) {
  case update.read(body, phone_id) {
    Error(unreadable) -> Ok(Error(unreadable))
    Ok(news) ->
      list.try_each(news, keep(database, _, floor_ms))
      |> result.map(Ok)
  }
}

fn keep(
  database: pog.Connection,
  news: update.News,
  floor_ms: Int,
) -> Result(Nil, Failure) {
  case news {
    update.Written(written_ms:, ..) if written_ms < floor_ms -> Ok(Nil)
    update.Written(post_id:, account:, phone:, message:, files:, written_ms:) -> {
      // First, so that the answer of the bot finds the account open.
      use _ <- result.try(chats.heard(database, account, phone, written_ms))
      let files =
        list.map(files, fn(file) { delivered.Attached(file.id, file.name, 0) })
      let kept = delivered.Kept(post_id, account, account, message, files)
      delivered.keep(database, surface.WhatsApp, kept, settle_ms: 0)
    }
    update.Tapped(account:, phone:, written_ms:) ->
      chats.heard(database, account, phone, written_ms)
    update.Failed(account:, phone:, code:) ->
      chats.refused(database, account, phone, why(code))
    update.Nothing -> Ok(Nil)
  }
}

/// 131047 is the word of WhatsApp for a message outside of the 24 hours.
fn why(code: Int) -> String {
  case code {
    131_047 -> "reply_window"
    _ -> "refused:" <> int.to_string(code)
  }
}
