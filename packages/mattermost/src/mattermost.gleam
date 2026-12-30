//// A chat as a surface of the personal agent, Mattermost, Slack, Telegram,
//// Discord, Microsoft Teams or WhatsApp: its API, the links to people and the
//// handled posts. The words of Mattermost name the parts for all.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import mattermost/accounts/handler as accounts
import mattermost/accounts/postgres as account_postgres
import mattermost/delivered
import mattermost/discord/web as discord_web
import mattermost/hold/postgres as holds
import mattermost/listing
import mattermost/outgoing
import mattermost/pass/handler as passes
import mattermost/ports
import mattermost/posts/postgres as posts
import mattermost/rest
import mattermost/restored/postgres as restored_postgres
import mattermost/since_restore
import mattermost/slack/receive
import mattermost/slack/web as slack_web
import mattermost/surface
import mattermost/teams/postgres as teams_addresses
import mattermost/teams/receive as teams_receive
import mattermost/teams/web as teams_web
import mattermost/telegram/receive as telegram_receive
import mattermost/telegram/send as telegram_send
import mattermost/telegram/web as telegram_web
import mattermost/text
import mattermost/whatsapp/chats
import mattermost/whatsapp/receive as whatsapp_receive
import mattermost/whatsapp/send as whatsapp_send
import mattermost/whatsapp/web as whatsapp_web
import mattermost/words
import mattermost_command
import pog

/// The database of one chat.
pub type Store =
  ports.Store(pog.Connection)

/// After `Unavailable` the outcome may be unknown; each step may be repeated.
pub type Failure =
  ports.Failure

/// A post that became a message of a session.
pub type Message =
  ports.Message

/// The question shown last for a post, and the digest of its action.
pub type Card =
  ports.Card

/// How long a link code works.
pub const code_seconds = accounts.code_seconds

/// The longest message that Mattermost takes, in characters.
pub const message_limit = text.message_limit

/// The text as Mattermost takes it.
pub const limit = text.limit

/// A chat of the installation.
pub type Surface =
  surface.Surface

pub const on_mattermost = surface.Mattermost

pub const on_slack = surface.Slack

pub const on_telegram = surface.Telegram

pub const on_discord = surface.Discord

pub const on_teams = surface.Teams

pub const on_whatsapp = surface.WhatsApp

pub const surface_name = surface.name

/// The conversation of a person that the posts open.
pub const conversation = surface.conversation

pub const surface_named = surface.named

pub const strong = surface.strong

/// A block that shows the text as it is: nothing in it is a link or an image.
pub const code_block = surface.code_block

/// What belongs to one chat.
pub fn postgres(database: pog.Connection, surface: Surface) -> Store {
  ports.Store(database, surface.conversation(surface))
}

/// A code of this person for any chat. It replaces their open one.
pub const issue_code = accounts.issue

/// `issue_code` with a life of its own, for tests of an expired code.
pub fn issue_code_for(
  store: Store,
  person_id: String,
  ttl_seconds ttl_seconds: Int,
) -> Result(String, Failure) {
  accounts.issue_for(store, person_id, ttl_seconds)
}

/// Code and account; who is linked now, `None` for a wrong or old code.
pub const link = accounts.link

/// `None` for an account that nobody linked.
pub const person_of = account_postgres.person_of

/// Only on this chat. Also drops the open code of the person.
pub const unlink = account_postgres.unlink

/// Whether the post was seen before, with or without a result.
pub const is_handled = posts.is_handled

/// Keeps a post that has no result to wait for.
pub const handled = posts.handled

/// Keeps a post that became the message `sequence` of a session.
pub const accepted = posts.accepted

/// Messages whose result was not delivered yet, the oldest first.
pub const pending = posts.pending

/// Whether a kept post brings the answer of a turn of a session.
pub const brought = posts.brought

/// Posts whose last card has an approval id that begins with `prefix`.
pub const cards = posts.cards

/// Nothing is left to deliver for this post.
pub const done = posts.done

/// Keeps which question the person saw last for this post.
pub const card_sent = posts.card_sent

/// The messages that a text takes on a chat, and how many of a result went.
pub const messages = outgoing.messages

pub const sent_parts = posts.sent_parts

pub const part_sent = posts.part_sent

/// Milliseconds, 0 for a new channel; never before `floor`.
pub const cursor = posts.cursor

/// A cursor never goes back.
pub const move_cursor = posts.move_cursor

/// Why the posts of a channel wait, `sign_in` or `no_answer`.
pub type Reason =
  ports.Reason

pub type Hold =
  ports.Hold

pub type Held =
  ports.Held

pub const sign_in = ports.SignIn

pub const no_answer = ports.NoAnswer

pub const begun = ports.Begun

/// The posts of this channel wait. The wait is `begun` once for a reason.
pub fn hold(
  store: Store,
  channel_id: String,
  reason: Reason,
  seen_ms seen_ms: Int,
) -> Result(Held, Failure) {
  holds.hold(store, channel_id, reason, seen_ms)
}

pub const held = holds.held

pub const release = holds.release

/// A pass of one hub at a time over the chat.
pub const alone = passes.alone

/// Account and direct channel of a linked person, and when they wrote there.
pub const chat_of = posts.chat_of

/// What `restored` did.
pub type Restored {
  Restored(codes: Int, links: Int, posts: Int)
}

/// Drops link codes and links, closes waiting posts, reads nothing from before now
/// again, `overlap_ms` behind a cursor. For a restore; a repeat moves the floor.
pub fn restored(
  database: pog.Connection,
  overlap_ms overlap_ms: Int,
) -> Result(Restored, Failure) {
  restored_postgres.restored(database, overlap_ms)
  |> result.map(fn(counts) {
    Restored(codes: counts.0, links: counts.1, posts: counts.2)
  })
}

/// Milliseconds of the last restore, 0 without one. Nothing older is read.
pub fn floor(store: Store) -> Result(Int, Failure) {
  restored_postgres.floor(store.database)
}

/// What a person asks for in a direct message.
pub type Command {
  Link(code: String)
  Approve(code: String)
  Deny(code: String)
  Stop
  Word(mattermost_command.Word)
  /// `/start`, which Telegram sends when a person opens the bot.
  Start
  Message
}

/// A command is its word and a code, or `stop`, and nothing else.
pub fn command(text: String) -> Command {
  words.command(text, Link, Approve, Deny, Stop, Start, Message, Word)
}

/// The channel is not a direct one of the bot with another account.
pub type NoPartner {
  NoPartner(channel: String)
}

/// The other account of a direct channel of the bot, `<id1>__<id2>`.
pub fn partner(name: String, bot bot: String) -> Result(String, NoPartner) {
  case string.split(name, "__") {
    [first, second] if first == bot && second != bot -> Ok(second)
    [first, second] if second == bot && first != bot -> Ok(first)
    _ -> Error(NoPartner(channel: name))
  }
}

/// A channel that the bot is in. `last_post_at` is in milliseconds.
pub type Channel {
  /// `kind` "D" is a direct channel of two accounts.
  Channel(id: String, kind: String, name: String, last_post_at: Int)
}

/// A post as it is now. Times are milliseconds; `delete_at` 0: not deleted.
pub type Post {
  /// `kind` is empty for a post of a person.
  Post(
    id: String,
    user_id: String,
    message: String,
    kind: String,
    create_at: Int,
    delete_at: Int,
    files: List(File),
  )
}

/// A file of a post.
pub type File {
  File(id: String, name: String, bytes: Int)
}

/// The most files of one post.
pub const post_files = 10

/// Why a call of the bot failed. It never holds the token or a body.
pub type ApiFailure =
  rest.Failure

/// The server answered with this status, which is not 2xx.
pub const refused = rest.Refused

/// Nothing goes out until the account writes again.
pub const outside_window = rest.OutsideWindow

/// The file is larger than the bot takes.
pub const over_limit = rest.OverLimit

/// Why, in words for the log.
pub const api_failure_to_string = rest.failure_to_string

/// The direct channel behind `<channel>:<thread>`, the id of a thread.
pub const direct = words.direct

/// Beside the text: a file uploaded to the chat, a file itself for a chat that
/// takes it only with the message, or a button that sends `value` back.
pub type Attachment {
  Stored(id: String)
  Held(name: String, content: BitArray)
  Button(label: String, value: String)
}

/// The calls of the bot.
pub type Api {
  Api(
    surface: Surface,
    me: fn() -> Result(String, ApiFailure),
    channels: fn() -> Result(List(Channel), ApiFailure),
    /// Posts of a channel changed since this time in milliseconds.
    posts: fn(String, Int) -> Result(List(Post), ApiFailure),
    /// Channel, message, files or buttons. A chat may leave buttons out.
    send: fn(String, String, List(Attachment)) -> Result(Nil, ApiFailure),
    /// The content of a file; `None` if the bot cannot have it.
    file: fn(String) -> Result(Option(BitArray), ApiFailure),
    /// Channel, name and content; what `send` takes.
    upload: fn(String, String, BitArray) -> Result(Attachment, ApiFailure),
  )
}

/// The REST API v4 at this address, with the token of the bot.
pub fn http(url: String, token: String) -> Api {
  let base = url <> "/api/v4"
  Api(
    surface: surface.Mattermost,
    me: listing.me(base, token),
    channels: listing.all(base, token, Channel),
    posts: listing.since(base, token, Post, File),
    send: fn(channel_id, message, files) {
      rest.send(base, token, channel_id, message, ids(files))
    },
    file: fn(file_id) {
      use id <- result.try(rest.identifier(file_id))
      rest.get_file(base <> "/files/" <> id, token)
    },
    upload: fn(channel_id, name, content) {
      rest.upload(base, token, channel_id, name, content) |> result.map(Stored)
    },
  )
}

/// The bot in a direct channel of Slack: it delivers only the other account.
const slack_bot = "slack"

/// The bot of Slack, with its token. It reads what `slack_receive` kept.
pub fn slack(database: pog.Connection, token: String) -> Api {
  slack_at(database, slack_web.slack.api, slack_web.slack.files, token)
}

/// `slack` for a stand-in of Slack in tests. `files` begins a file's address.
pub fn slack_at(
  database: pog.Connection,
  api api: String,
  files files: String,
  token token: String,
) -> Api {
  let hosts = slack_web.Hosts(api:, files:)
  delivering(
    database,
    surface.Slack,
    me: slack_bot,
    send: fn(channel_id, message, files) {
      let files = #(ids(files), buttons(files))
      slack_web.send(hosts, token, channel_id, message, files.0, files.1)
    },
    file: slack_web.file(hosts, token, _),
    upload: fn(_, name, content) {
      slack_web.upload(hosts, token, name, content) |> result.map(Stored)
    },
  )
}

pub const telegram_api = telegram_web.api

/// The bot of Telegram, reading what `telegram_poll` kept.
pub fn telegram(
  database: pog.Connection,
  api api: String,
  token token: String,
) -> Api {
  delivering(
    database,
    surface.Telegram,
    me: "telegram",
    send: one_by_one(
      fn(chat, text, buttons) {
        telegram_send.text(database, api, token, chat, text, buttons)
      },
      fn(chat, name, content) {
        telegram_web.send_document(api, token, chat, name, content)
      },
    ),
    file: telegram_web.file(api, token, _),
    upload: fn(_, name, content) { Ok(Held(name:, content:)) },
  )
}

/// Where Discord is, and another place only for a stand-in of it in tests.
pub type DiscordHosts =
  discord_web.Hosts

pub const discord_hosts = discord_web.discord

/// Where a stand-in of Discord is. Its Gateway may be without TLS.
pub const discord_stand_in = discord_web.stand_in

/// The bot of Discord, with its token. It reads what `discord_hear` kept.
pub fn discord(
  database: pog.Connection,
  hosts hosts: DiscordHosts,
  token token: String,
) -> Api {
  delivering(
    database,
    surface.Discord,
    me: "discord",
    send: one_by_one(
      fn(chat, text, buttons) {
        discord_web.send_message(hosts, token, chat, text, buttons)
      },
      fn(chat, name, content) {
        discord_web.send_file(hosts, token, chat, name, content)
      },
    ),
    file: discord_web.file(hosts, token, _),
    upload: fn(_, name, content) { Ok(Held(name:, content:)) },
  )
}

/// Why a poll did not go on.
pub type NotPolled =
  telegram_receive.NotPolled

/// Keeps what was written from `offset` on; answers the offset to ask next.
pub const telegram_poll = since_restore.telegram_poll

/// An application of Teams: its id, its secret and the id of its tenant.
pub type TeamsBot =
  teams_web.Bot

pub const teams_bot = teams_web.Bot

/// Where Microsoft is, or for tests a stand-in of it.
pub type TeamsHosts =
  teams_web.Hosts

pub const teams_hosts = teams_web.teams

pub const teams_stand_in = teams_web.stand_in

/// The bot of Teams, which posts no files. `now` is the clock in milliseconds.
pub fn teams(
  database: pog.Connection,
  hosts hosts: TeamsHosts,
  bot bot: TeamsBot,
  now now: fn() -> Int,
) -> Api {
  delivering(
    database,
    surface.Teams,
    me: "teams",
    send: fn(channel_id, message, files) {
      case teams_addresses.find(database, channel_id) {
        Ok(Some(to)) ->
          teams_web.send(
            hosts,
            bot,
            service_url: to.service_url,
            conversation: to.conversation,
            message:,
            buttons: buttons(files),
            now_ms: now(),
          )
        Ok(None) -> Error(rest.UnexpectedId(channel_id))
        Error(_) -> Error(rest.Unstored)
      }
    },
    // A file of Teams takes a certificate of the application to be read, and
    // the consent of the person for each one to be posted.
    file: fn(_) { Ok(None) },
    upload: fn(_, _, _) { Error(rest.NoFiles) },
  )
}

/// Why a call of the Bot Connector was not taken.
pub type TeamsRefused =
  teams_receive.Refused

/// The status to answer such a call with, and a word for it.
pub const teams_answer = teams_receive.answer

/// Checks a call of the Bot Connector and keeps what a person wrote.
pub const teams_receive = teams_receive.receive

/// Where the bot of WhatsApp calls, its access token, the id of its number and
/// how to select an approved template for each account.
pub const whatsapp_cloud = whatsapp_web.Cloud

/// The bot against the addresses of Meta.
pub const whatsapp_of_meta = whatsapp_web.of_meta

/// The bot of WhatsApp. It reads what `whatsapp_receive` kept.
pub fn whatsapp(database: pog.Connection, cloud: whatsapp_web.Cloud) -> Api {
  delivering(
    database,
    surface.WhatsApp,
    me: "whatsapp",
    send: one_by_one(
      whatsapp_send.text(database, cloud),
      whatsapp_send.file(database, cloud),
    ),
    file: whatsapp_web.file(cloud, _),
    upload: fn(_, name, content) {
      whatsapp_web.takes(name, content) |> result.replace(Held(name:, content:))
    },
  )
}

/// Whether the call of the webhook carries the signature of the app.
pub const whatsapp_signed = whatsapp_receive.signed

/// Keeps what a call of the webhook says of the number with this id.
pub const whatsapp_receive = since_restore.whatsapp_receive

/// What did not arrive on WhatsApp: `why` is `reply_window` or `refused:<code>`.
pub type NotSent =
  chats.Held

/// `None` while everything arrived at the account of this person.
pub const whatsapp_not_sent = chats.of_person

/// A chat that delivers what people write. It is read from the database.
fn delivering(
  database: pog.Connection,
  surface: Surface,
  me me: String,
  send send: fn(String, String, List(Attachment)) -> Result(Nil, ApiFailure),
  file file: fn(String) -> Result(Option(BitArray), ApiFailure),
  upload upload: fn(String, String, BitArray) -> Result(Attachment, ApiFailure),
) -> Api {
  Api(
    surface:,
    me: fn() { Ok(me) },
    channels: delivered.listed(database, surface, me, Channel),
    posts: delivered.posts(database, surface, Post, File),
    send:,
    file:,
    upload:,
  )
}

/// A text, then each file, for a chat that takes a file only with a message.
fn one_by_one(
  text: fn(String, String, List(#(String, String))) -> Result(Nil, ApiFailure),
  document: fn(String, String, BitArray) -> Result(Nil, ApiFailure),
) -> fn(String, String, List(Attachment)) -> Result(Nil, ApiFailure) {
  fn(chat, message, files) {
    use _ <- result.try(text(chat, message, buttons(files)))
    use file <- list.try_each(files)
    case file {
      Held(name:, content:) -> document(chat, name, content)
      Button(..) -> Ok(Nil)
      // Such a chat gives no id before a file is shown.
      Stored(id:) -> Error(rest.UnexpectedId(id))
    }
  }
}

/// The ids of files that a chat holds.
fn ids(files: List(Attachment)) -> List(String) {
  use file <- list.filter_map(files)
  case file {
    Stored(id:) -> Ok(id)
    Held(..) | Button(..) -> Error(Nil)
  }
}

fn buttons(files: List(Attachment)) -> List(#(String, String)) {
  use file <- list.filter_map(files)
  case file {
    Button(label:, value:) -> Ok(#(label, value))
    Stored(..) | Held(..) -> Error(Nil)
  }
}

/// The address of a new websocket of Socket Mode, with the token of the app.
pub fn slack_open(token: String) -> Result(String, ApiFailure) {
  slack_web.open(slack_web.slack, token)
}

/// `slack_open` against another address, for a stand-in of Slack in tests.
pub const slack_open_at = slack_web.open_at

/// What to do with a frame of the websocket: what to send back, so that Slack
/// does not send it again, and whether the connection is at its end.
pub type Heard =
  receive.Heard

/// Why a frame was not taken. Without a reply Slack sends it again.
pub type NotHeard =
  receive.NotHeard

/// Keeps the message of a frame before it says that it has it.
pub const slack_receive = receive.receive
