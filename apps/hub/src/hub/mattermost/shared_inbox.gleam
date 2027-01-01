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
import mattermost.{type Channel}
import mattermost_rooms.{type Open, type Post, type Rooms} as rooms

/// A post may be stored a little after a later one.
const overlap_ms = 1000

/// Stores which channels the bot is in, and what people call them.
pub fn refresh(context: Context, bot: Mattermost) -> Nil {
  use chat <- of_mattermost(context, bot)
  use channels <- result.try(from_chat(chat.channels(), "the channels"))
  rooms.see(context.database, bot.api.surface, channels)
  |> log.failed("the shared channels")
}

/// A channel that fails holds up no other.
pub fn read_with(
  context: Context,
  bot: Mattermost,
  still_mine: fn() -> Bool,
  command: fn(Mention, Recipient) -> Option(fn() -> Nil),
) -> Nil {
  use chat <- of_mattermost(context, bot)
  use sharing <- result.try(
    rooms.is_sharing(context.database) |> log.failed("the shared channels"),
  )
  use <- bool.guard(!sharing, Ok(Nil))
  use floor <- result.try(
    mattermost.floor(bot.store) |> log.failed("the floor"),
  )
  use channels <- result.map(from_chat(bot.api.channels(), "the channels"))
  let floor_ms = floor - overlap_ms
  use channel <- list.each(channels)
  use <- bool.guard(!list.contains(["O", "P"], channel.kind), Nil)
  let _ = room(context, bot, chat, channel, floor_ms, still_mine, command)
  Nil
}

fn of_mattermost(
  context: Context,
  bot: Mattermost,
  run: fn(Rooms) -> Result(Nil, log.Postponed),
) -> Nil {
  case context.rooms, bot.api.surface == mattermost.on_mattermost {
    None, _ | _, False -> Nil
    Some(chat), True -> {
      let _ = run(chat)
      Nil
    }
  }
}

fn room(
  context: Context,
  bot: Mattermost,
  chat: Rooms,
  channel: Channel,
  floor_ms: Int,
  still_mine: fn() -> Bool,
  command: fn(Mention, Recipient) -> Option(fn() -> Nil),
) -> Result(Nil, log.Postponed) {
  use open <- result.try(
    rooms.open(context.database, channel.id)
    |> log.failed("a shared channel"),
  )
  case open {
    None -> Ok(Nil)
    Some(open) ->
      read_room(
        context,
        bot,
        chat,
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
  channel: Channel,
  open: Open,
  floor_ms: Int,
  still_mine: fn() -> Bool,
  command: fn(Mention, Recipient) -> Option(fn() -> Nil),
) -> Result(Nil, log.Postponed) {
  let id = channel.id
  use cursor <- result.try(
    mattermost.cursor(bot.store, id) |> log.failed("the cursor"),
  )
  use <- bool.guard(channel.last_post_at <= cursor, Ok(Nil))
  use name <- result.try(from_chat(chat.name(), "the name of the bot"))
  // Nothing written before the yes, or before a restore, is answered.
  let oldest = int.max(open.since_ms, floor_ms)
  use posts <- result.try(
    chat.posts(id, int.max(oldest, cursor - 1000)) |> from_chat("the posts"),
  )
  let mentions =
    posts
    |> list.filter(fn(post) {
      !post.automated
      && post.delete_at == 0
      // A word corrected before the post was read. A mention that somebody
      // writes into an old post is none.
      && { post.edit_at == 0 || post.create_at > cursor }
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
