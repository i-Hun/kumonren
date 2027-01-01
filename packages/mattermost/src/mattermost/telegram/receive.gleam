//// Slice: one long poll of Telegram. What it delivers is kept before the next
//// call confirms it, so nothing is lost in between.

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import mattermost/delivered
import mattermost/ports.{type Failure}
import mattermost/push
import mattermost/rest
import mattermost/surface
import mattermost/telegram/group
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
  database: pog.Connection,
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
  list.try_fold(updates, #(offset, None), fn(state, one) {
    let #(next, username) = state
    use _ <- result.try(
      keep(database, one.news, floor_ms:) |> result.map_error(NotKept),
    )
    use username <- result.map(case one.news {
      update.Shared(chat, Some(message), files)
        if message.post.written_ms >= floor_ms
      ->
        shared(
          database,
          api,
          token,
          chat.id,
          message,
          files,
          username,
          edited: False,
        )
      update.SharedEdit(chat, message) if message.post.written_ms >= floor_ms ->
        shared(
          database,
          api,
          token,
          chat.id,
          message,
          [],
          username,
          edited: True,
        )
      update.Shared(..)
      | update.SharedEdit(..)
      | update.Posted(..)
      | update.Edited(..)
      | update.Left(_)
      | update.Nothing -> Ok(username)
      update.Pressed(press:, ..) -> {
        // Only the clock on the button waits for it.
        let _ = web.answer_press(api, token, press)
        Ok(username)
      }
    })
    #(int.max(next, one.id + 1), username)
  })
  |> result.map(fn(state) { state.0 })
}

fn shared(
  database: pog.Connection,
  api: String,
  token: String,
  room: String,
  message: group.Message,
  files: List(update.File),
  username: Option(String),
  edited edited: Bool,
) -> Result(Option(String), NotPolled) {
  use open <- result.try(
    push.is_open(database, room) |> result.map_error(NotKept),
  )
  case open {
    None -> Ok(username)
    // Without the files a caption is not read at all.
    Some(False) if message.captioned -> Ok(username)
    Some(_) -> {
      use username <- result.try(case username, group.needs_username(message) {
        None, True ->
          web.username(api, token)
          |> result.map(Some)
          |> result.map_error(NoUpdates)
        _, _ -> Ok(username)
      })
      let request = option.then(username, group.request(message, _))
      let main = post(message.post, message.parent, request)
      case edited {
        True -> push.edit_telegram(database, room, main)
        False -> {
          let parent = option.map(message.embedded, post(_, "", None))
          let files =
            list.map(files, fn(file) {
              delivered.Attached(file.id, file.name, file.bytes)
            })
          push.telegram(database, room, message.topic, main, parent, files)
        }
      }
      |> result.map_error(NotKept)
      |> result.replace(username)
    }
  }
}

fn post(
  found: group.Post,
  parent: String,
  request: Option(String),
) -> push.TelegramPost {
  push.TelegramPost(
    found.id,
    parent,
    found.sender,
    found.author,
    group.clean(found.text),
    found.written_ms,
    request,
  )
}

/// Keeps a private update or discovers a shared chat.
pub fn keep(
  database: pog.Connection,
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
      delivered.keep(database, surface.Telegram, kept, settle_ms: case parts {
        True -> settle_ms
        False -> 0
      })
    }
    update.Pressed(post_id:, channel_id:, user_id:, message:, ..) ->
      delivered.Kept(post_id:, channel_id:, user_id:, message:, files: [])
      |> delivered.keep(database, surface.Telegram, _, settle_ms: 0)
    update.Edited(post_id:, message:) ->
      delivered.edit(database, surface.Telegram, post_id, message)
    update.Shared(chat, ..) ->
      push.see_group(database, chat.id, chat.title, chat.private)
    update.Left(room) -> push.leave_group(database, room)
    update.SharedEdit(..) | update.Nothing -> Ok(Nil)
  }
}
