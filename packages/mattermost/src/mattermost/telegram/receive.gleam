//// Slice: one long poll of Telegram. What it delivers is kept before the next
//// call confirms it, so nothing is lost in between.

import gleam/int
import gleam/list
import gleam/result
import mattermost/delivered
import mattermost/ports.{type Failure}
import mattermost/rest
import mattermost/telegram/update
import mattermost/telegram/web
import pog

/// How long after its last part a message with several files is read. Telegram
/// sends the parts one right after another.
const settle_ms = 2000

/// Why the poll did not go on. The next one asks for the same again.
pub type NotPolled {
  NoUpdates(rest.Failure)
  NotKept(Failure)
}

/// Asks for what was written from the update `offset` on, waiting up to
/// `wait_seconds` for something, and confirms all before it. The answer is the
/// offset of the next call. A message written before `floor_ms` is not taken.
pub fn poll(
  db: pog.Connection,
  api: String,
  token: String,
  offset offset: Int,
  wait_seconds wait_seconds: Int,
  floor_ms floor_ms: Int,
) -> Result(Int, NotPolled) {
  use body <- result.try(
    web.get_updates(api, token, offset, wait_seconds)
    |> result.map_error(NoUpdates),
  )
  use updates <- result.try(
    update.read(body)
    |> result.map_error(fn(error) { NoUpdates(rest.UnexpectedReply(error)) }),
  )
  list.try_fold(updates, offset, fn(next, one) {
    use _ <- result.map(
      keep(db, one.news, floor_ms:) |> result.map_error(NotKept),
    )
    int.max(next, one.id + 1)
  })
}

/// Keeps what one update brought.
pub fn keep(
  db: pog.Connection,
  news: update.News,
  floor_ms floor_ms: Int,
) -> Result(Nil, Failure) {
  case news {
    update.Posted(written_ms:, ..) if written_ms < floor_ms -> Ok(Nil)
    update.Posted(post_id:, channel_id:, user_id:, message:, files:, parts:, ..) -> {
      let files =
        list.map(files, fn(file) {
          delivered.Attached(file.id, file.name, file.bytes)
        })
      let kept =
        delivered.Kept(post_id:, channel_id:, user_id:, message:, files:)
      delivered.keep(db, kept, settle_ms: case parts {
        True -> settle_ms
        False -> 0
      })
    }
    update.Edited(post_id:, message:) -> delivered.edit(db, post_id, message)
    update.Nothing -> Ok(Nil)
  }
}
