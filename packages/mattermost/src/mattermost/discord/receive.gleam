//// Slice: what the Gateway delivers becomes a message that waits, or changes
//// one. It is kept before the session counts it as received.

import gleam/int
import gleam/list
import mattermost/delivered
import mattermost/discord/protocol
import mattermost/discord/web
import mattermost/ports.{type Failure}
import mattermost/surface
import pog

/// The first second of 2015, from which the ids of Discord count their time.
const epoch_ms = 1_420_070_400_000

/// An id holds its time of writing above 22 other bits.
const id_step = 4_194_304

/// The smallest id of something written at this time.
pub fn first_id_at(ms: Int) -> Int {
  int.max(0, ms - epoch_ms) * id_step
}

/// Keeps what one event brought. A message written before `floor_ms` is not
/// taken.
pub fn keep(
  database: pog.Connection,
  news: protocol.News,
  floor_ms floor_ms: Int,
) -> Result(Nil, Failure) {
  case news {
    protocol.Posted(post_id:, channel_id:, user_id:, message:, files:) ->
      case web.number(post_id) {
        Ok(id) if id >= { floor_ms - epoch_ms } * id_step -> {
          let files =
            list.map(files, fn(file) {
              delivered.Attached(file.id, file.name, file.bytes)
            })
          delivered.Kept(post_id:, channel_id:, user_id:, message:, files:)
          |> delivered.keep(database, surface.Discord, _, settle_ms: 0)
        }
        Ok(_) | Error(web.NotNumber) -> Ok(Nil)
      }
    protocol.Edited(post_id:, message:) ->
      delivered.edit(database, surface.Discord, post_id, message)
    protocol.Deleted(post_id:) ->
      delivered.drop(database, surface.Discord, post_id)
    protocol.Pressed(post_id:, channel_id:, user_id:, message:, ..) -> {
      let posted =
        protocol.Posted(post_id:, channel_id:, user_id:, message:, files: [])
      keep(database, posted, floor_ms:)
    }
    protocol.Ready(..) | protocol.Resumed | protocol.Nothing -> Ok(Nil)
  }
}
