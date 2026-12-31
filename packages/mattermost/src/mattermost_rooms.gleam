//// The third public file of the mattermost module: channels that a team shares
//// with the bot. Another chat adds only its own `Rooms`.

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import mattermost.{type ApiFailure, type Failure}
import mattermost/listing
import mattermost/ports
import mattermost/push
import mattermost/rest as transport
import mattermost/rooms/http as rest
import mattermost/rooms/postgres
import mattermost/slack/rooms as slack_rooms
import pog

/// The most messages of a thread that are read.
pub const thread_limit = 100

/// What the shared channels need from a chat, beside `mattermost.Api`.
pub type Rooms {
  Rooms(
    channels: fn() -> Result(List(Shareable), ApiFailure),
    /// The username of the bot, which a mention names.
    name: fn() -> Result(String, ApiFailure),
    account: fn(String) -> Result(Account, ApiFailure),
    /// Posts of a channel changed since this time in milliseconds.
    posts: fn(String, Int) -> Result(List(Post), ApiFailure),
    /// The newest posts of the thread with this root, at most `thread_limit`
    /// and one, so that a cut is seen.
    thread: fn(String) -> Result(List(Post), ApiFailure),
  )
}

pub type Account {
  Account(name: String, bot: Bool)
}

/// `root_id` is empty for a post that begins no reply. `automated` is a post of
/// the system, a bot or a webhook. Times are milliseconds, 0 for never.
pub type Post {
  Post(
    id: String,
    root_id: String,
    user_id: String,
    message: String,
    automated: Bool,
    create_at: Int,
    edit_at: Int,
    delete_at: Int,
  )
}

/// The calls of the REST API v4 of Mattermost.
pub fn mattermost(url: String, token: String) -> Rooms {
  let base = url <> "/api/v4"
  Rooms(
    channels: listing.shareable(
      base,
      token,
      fn(id, name, private, last_post_at) {
        Shareable(Listed(id, name, private), last_post_at)
      },
    ),
    name: fn() { rest.me_name(base, token) },
    account: rest.account(base, token, _, Account),
    posts: fn(room, since) { rest.since(base, token, room, since, Post) },
    thread: fn(root) { rest.thread(base, token, root, thread_limit + 1, Post) },
  )
}

/// A chat that delivers its messages before the hub reads them.
pub type Push {
  Slack(api: String, token: String)
  Telegram
}

pub const slack_api = "https://slack.com/api"

/// Slack has a membership list; Telegram discovers groups while receiving.
/// The list is unknown when the Slack app has no channel scopes.
pub fn refresh(
  database: pog.Connection,
  source: Push,
) -> Result(Bool, Failure) {
  case source {
    Telegram -> Ok(True)
    Slack(api:, token:) -> {
      use channels <- result.try(
        slack_rooms.channels(api, token, Listed)
        |> result.map_error(fn(error) {
          ports.Defect(mattermost.api_failure_to_string(error))
        }),
      )
      case channels {
        Some(channels) ->
          see(database, mattermost.on_slack, channels) |> result.replace(True)
        None -> Ok(False)
      }
    }
  }
}

pub type Pending =
  push.Pending

pub const pending = push.pending

pub const handled = push.done

pub const prune = push.prune

pub const slack_bot = slack_rooms.bot

pub const slack_request = slack_rooms.request

pub fn slack_thread_gone(failure: ApiFailure) -> Bool {
  case transport.refusal(failure) {
    Some("thread_not_found")
    | Some("message_not_found")
    | Some("channel_not_found")
    | Some("not_in_channel") -> True
    Some(_) | None -> False
  }
}

pub fn telegram_address(post: Pending) -> String {
  post.room
  <> ":"
  <> post.topic
  <> ":"
  <> post.reply
  <> ":"
  <> post.root
  <> ":"
  <> int.to_string(post.written_ms)
}

/// The history query is scoped by the mention timestamp as well as the thread.
pub fn slack_thread(
  api: String,
  token: String,
  post: Pending,
) -> Result(List(Post), ApiFailure) {
  slack_rooms.thread(
    api,
    token,
    post.room,
    post.root,
    slack_rooms.latest(post.id),
    thread_limit + 1,
    fn(id, root, sender, text, automated, written, edited, deleted) {
      Post(
        id,
        slack_rooms.latest(root),
        sender,
        text,
        automated,
        written,
        edited,
        deleted,
      )
    },
  )
}

/// The database has already confined these posts to the topic or ancestors.
pub fn telegram_thread(
  database: pog.Connection,
  mention: Pending,
) -> Result(List(Post), Failure) {
  use posts <- result.map(push.context(database, mention))
  use post <- list.map(posts)
  Post(
    post.id,
    mention.root,
    post.author,
    post.text,
    False,
    post.written_ms,
    0,
    0,
  )
}

/// A public or private channel and the cursor reported by the chat.
pub type Shareable {
  Shareable(listed: Listed, last_post_at: Int)
}

/// A channel as the chat reports it.
pub type Listed {
  Listed(id: String, name: String, private: Bool)
}

pub type Room {
  Room(
    id: String,
    name: String,
    private: Bool,
    allowed: Bool,
    team: Option(String),
    /// The word of its chat, as `mattermost.conversation` gives it.
    surface: String,
  )
}

/// A channel that may be read now. Nothing written before `since_ms` counts.
pub type Open {
  Open(since_ms: Int, team: Option(String))
}

/// The thread of a shared conversation and its sender.
pub type Mark {
  Mark(room: String, root: String, person: String, linked: Bool)
}

pub fn is_sharing(database: pog.Connection) -> Result(Bool, Failure) {
  postgres.sharing(database)
}

pub fn set_sharing(database: pog.Connection, on: Bool) -> Result(Nil, Failure) {
  postgres.set_sharing(database, on)
}

/// All channels of this chat that the bot is in now.
pub fn see(
  database: pog.Connection,
  surface: mattermost.Surface,
  rooms: List(Listed),
) -> Result(Nil, Failure) {
  postgres.see(
    database,
    mattermost.conversation(surface),
    list.map(rooms, fn(room) { #(room.id, room.name, room.private) }),
  )
}

pub fn list(database: pog.Connection) -> Result(List(Room), Failure) {
  use rooms <- result.map(postgres.list(database))
  use #(id, name, private, allowed, team, surface) <- list.map(rooms)
  Room(id:, name:, private:, allowed:, team:, surface:)
}

/// `False` for a channel that the bot is not in.
pub fn allow(
  database: pog.Connection,
  room_id: String,
  team: Option(String),
) -> Result(Bool, Failure) {
  postgres.allow(database, room_id, option.unwrap(team, ""))
}

pub fn disallow(
  database: pog.Connection,
  room_id: String,
) -> Result(Bool, Failure) {
  postgres.disallow(database, room_id)
}

/// `None` while sharing is off or the channel is not allowed.
pub fn open(
  database: pog.Connection,
  room_id: String,
) -> Result(Option(Open), Failure) {
  use found <- result.map(postgres.open(database, room_id))
  option.map(found, fn(open) { Open(since_ms: open.0, team: open.1) })
}

/// The conversation of this sender in this thread, `new_id` when there is none.
/// It is marked as shared before anything is written there.
pub fn thread(
  database: pog.Connection,
  room_id: String,
  root_id: String,
  person_id: String,
  new_id: String,
) -> Result(String, Failure) {
  use _ <- result.try(postgres.add_thread(
    database,
    new_id,
    room_id,
    root_id,
    person_id,
  ))
  use found <- result.try(postgres.find_thread(
    database,
    room_id,
    root_id,
    person_id,
  ))
  case found {
    Some(id) -> Ok(id)
    None -> Error(ports.Defect("a thread without a conversation"))
  }
}

pub fn find_thread(
  database: pog.Connection,
  room_id: String,
  root_id: String,
  person_id: String,
) -> Result(Option(String), Failure) {
  postgres.find_thread(database, room_id, root_id, person_id)
}

/// `None` for a conversation that is not shared.
pub fn mark_of(
  database: pog.Connection,
  session_id: String,
) -> Result(Option(Mark), Failure) {
  use found <- result.map(postgres.thread_of(database, session_id))
  option.map(found, fn(mark) {
    Mark(room: mark.0, root: mark.1, person: mark.2, linked: mark.3)
  })
}

/// Where a reply into a thread goes: the channel that `Api.send` takes.
pub fn address(room_id: String, root_id: String) -> String {
  room_id <> ":" <> root_id
}

/// The room of an address of a thread, `None` for a direct channel.
pub fn room_of(
  database: pog.Connection,
  channel_id: String,
) -> Result(Option(String), Failure) {
  case string.split_once(channel_id, ":") {
    Error(Nil) -> Ok(None)
    Ok(#(room, _)) -> {
      use rooms <- result.map(postgres.list(database))
      case list.any(rooms, fn(found) { found.0 == room }) {
        True -> Some(room)
        False -> None
      }
    }
  }
}

/// Whether the text names `@name` itself, not a longer or another name.
pub fn mentions(text: String, name: String) -> Bool {
  case cut(text, name) {
    [_] -> False
    _ -> True
  }
}

pub fn without_mention(text: String, name: String) -> String {
  cut(text, name) |> string.concat |> string.trim
}

/// The text between the mentions of `name`.
fn cut(text: String, name: String) -> List(String) {
  let letters = string.to_graphemes(text)
  let wanted = string.to_graphemes("@" <> string.lowercase(name))
  split(letters, wanted, "", "", [])
}

fn split(
  rest: List(String),
  wanted: List(String),
  before: String,
  piece: String,
  pieces: List(String),
) -> List(String) {
  case rest {
    [] -> list.reverse([piece, ..pieces])
    [letter, ..others] -> {
      let length = list.length(wanted)
      let found =
        { before == "" || !is_name_letter(before) && before != "." }
        && list.map(list.take(rest, length), string.lowercase) == wanted
        && ends(list.drop(rest, length))
      case found {
        True ->
          split(list.drop(rest, length), wanted, "x", "", [piece, ..pieces])
        False -> split(others, wanted, letter, piece <> letter, pieces)
      }
    }
  }
}

/// A dot ends a name only when no letter of a name follows it.
fn ends(after: List(String)) -> Bool {
  case after {
    [] -> True
    [".", next, ..] -> !is_name_letter(next)
    [next, ..] -> !is_name_letter(next)
  }
}

fn is_name_letter(letter: String) -> Bool {
  string.contains(
    "abcdefghijklmnopqrstuvwxyz0123456789_-@",
    string.lowercase(letter),
  )
}
