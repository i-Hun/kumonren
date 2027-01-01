//// Mentions of the bot in the channels that a team shares. Nothing of
//// a channel is read while sharing is off or the channel is not allowed.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/context.{type Context, type Mattermost}
import hub/mattermost/log
import hub/mattermost/recipient.{type Recipient}
import hub/mattermost/shared_input
import hub/mattermost/shared_intake.{type Mention, Mention}
import mattermost
import mattermost_rooms.{type Open, type Post, type Rooms, type Shareable} as rooms

/// A post may be stored a little after a later one.
const overlap_ms = 1000

/// A channel that fails holds up no other.
pub fn read_with(
  context: Context,
  bot: Mattermost,
  still_mine: fn() -> Bool,
  command: fn(Mention, Recipient) -> Option(fn() -> Nil),
) -> Nil {
  case context.rooms, bot.api.surface == mattermost.on_mattermost {
    None, _ | _, False -> Nil
    Some(chat), True -> {
      let _ = {
        use floor <- result.try(
          mattermost.floor(bot.store) |> log.failed("the floor"),
        )
        use channels <- result.try(
          chat.channels()
          |> result.map_error(mattermost.api_failure_to_string)
          |> log.failed("the channels"),
        )
        let floor_ms = floor - overlap_ms
        let listed = list.map(channels, fn(channel) { channel.listed })
        use Nil <- result.try(
          rooms.see(context.database, bot.api.surface, listed)
          |> log.failed("the shared channels"),
        )
        use name <- result.try(
          chat.name()
          |> result.map_error(mattermost.api_failure_to_string)
          |> log.failed("the name of the bot"),
        )
        list.each(channels, fn(channel) {
          let _ =
            room(
              context,
              bot,
              chat,
              name,
              channel,
              floor_ms,
              still_mine,
              command,
            )
          Nil
        })
        Ok(Nil)
      }
      Nil
    }
  }
}

fn room(
  context: Context,
  bot: Mattermost,
  chat: Rooms,
  name: String,
  channel: Shareable,
  floor_ms: Int,
  still_mine: fn() -> Bool,
  command: fn(Mention, Recipient) -> Option(fn() -> Nil),
) -> Result(Nil, log.Postponed) {
  use open <- result.try(
    rooms.open(context.database, channel.listed.id)
    |> log.failed("a shared channel"),
  )
  case open {
    None -> Ok(Nil)
    Some(open) ->
      read_room(
        context,
        bot,
        chat,
        name,
        channel,
        open,
        floor_ms,
        still_mine,
        command,
      )
  }
}

fn read_room(
  context: Context,
  bot: Mattermost,
  chat: Rooms,
  name: String,
  channel: Shareable,
  open: Open,
  floor_ms: Int,
  still_mine: fn() -> Bool,
  command: fn(Mention, Recipient) -> Option(fn() -> Nil),
) -> Result(Nil, log.Postponed) {
  let id = channel.listed.id
  use cursor <- result.try(
    mattermost.cursor(bot.store, id) |> log.failed("the cursor"),
  )
  use <- bool.guard(channel.last_post_at <= cursor, Ok(Nil))
  // Nothing written before the yes, or before a restore, is answered.
  let oldest = int.max(open.since_ms, floor_ms)
  use posts <- result.try(
    chat.posts(id, int.max(oldest, cursor - 1000))
    |> result.map_error(mattermost.api_failure_to_string)
    |> log.failed("the posts"),
  )
  let mentions =
    posts
    |> list.filter(fn(post) {
      !post.automated
      && post.delete_at == 0
      && post.edit_at == 0
      && post.create_at >= oldest
      && rooms.mentions(post.message, name)
    })
    |> list.sort(fn(a, b) { int.compare(a.create_at, b.create_at) })
  use Nil <- result.try(
    list.try_each(mentions, fn(post) {
      use <- bool.guard(!still_mine(), Error(log.Waiting))
      let root = case post.root_id {
        "" -> post.id
        root -> root
      }
      let request = rooms.without_mention(post.message, name)
      let human = fn() {
        chat.account(post.user_id)
        |> result.map(fn(account) { !account.bot })
        |> from_chat("an account of the chat")
      }
      shared_intake.handle_with(
        context,
        bot,
        Mention(
          room: id,
          root:,
          address: rooms.address(id, root),
          id: post.id,
          sender: post.user_id,
          written_ms: post.create_at,
          request:,
          human:,
          files: fn() {
            // A list that cannot be read must not refuse a mention without files.
            case post.has_files {
              True -> chat.files(post.id)
              False -> Ok([])
            }
          },
          input: fn(files) { input(chat, root, post, request, files) },
        ),
        command,
      )
    }),
  )
  let read =
    list.fold(posts, channel.last_post_at, fn(latest, post) {
      int.max(latest, post.create_at)
    })
  mattermost.move_cursor(bot.store, id, read)
  |> log.failed("the cursor")
}

fn input(
  chat: Rooms,
  root: String,
  post: Post,
  request: String,
  files: List(String),
) -> Result(String, log.Postponed) {
  use posts <- result.try(
    chat.thread(root) |> from_chat("a thread of the chat"),
  )
  shared_input.text(posts, root, post, request, files, fn(user) {
    chat.account(user)
    |> result.map(fn(account) { account.name })
    |> from_chat("an account of the chat")
  })
}

fn from_chat(
  found: Result(a, mattermost.ApiFailure),
  what: String,
) -> Result(a, log.Postponed) {
  found
  |> result.map_error(mattermost.api_failure_to_string)
  |> log.failed(what)
}
