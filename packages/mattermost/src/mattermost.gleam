//// Mattermost as a surface of the personal agent: its API, the links of
//// accounts to people and the posts that were handled.

import ffi
import gleam/dict
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option}
import gleam/result
import gleam/string
import mattermost/accounts/handler as accounts
import mattermost/accounts/postgres as account_postgres
import mattermost/markdown
import mattermost/ports
import mattermost/posts/postgres as post_postgres
import mattermost/rest
import mattermost/restored/postgres as restored_postgres
import pog

/// Its functions are for this module.
pub type Store =
  ports.Store

/// After `Unavailable` the outcome may be unknown; every step here may be
/// repeated.
pub type Failure =
  ports.Failure

/// A post that became a message of a session.
pub type Message =
  ports.Message

/// The question that the person saw last for a post, and the digest of the
/// action it asks for.
pub type Card =
  ports.Card

/// How long a link code works.
pub const code_seconds = 600

/// The longest message that Mattermost takes, in characters.
pub const message_limit = markdown.message_limit

/// Of a link code the tables hold only the digest.
pub fn postgres(db: pog.Connection) -> Store {
  ports.Store(
    add_code: fn(person, digest, ttl) {
      account_postgres.add_code(db, person, digest, ttl)
    },
    link: fn(digest, user) { account_postgres.link(db, digest, user) },
    person_of: account_postgres.person_of(db, _),
    unlink: account_postgres.unlink(db, _),
    is_handled: post_postgres.is_handled(db, _),
    handled: fn(post, channel, user) {
      post_postgres.handled(db, post, channel, user)
    },
    accepted: post_postgres.accepted(db, _),
    pending: fn() { post_postgres.pending(db) },
    cards: fn(user, channel, prefix) {
      post_postgres.cards(db, user, channel, prefix)
    },
    done: post_postgres.done(db, _),
    card_sent: fn(post, approval, digest) {
      post_postgres.card_sent(db, post, approval, digest)
    },
    cursor: post_postgres.cursor(db, _),
    move_cursor: fn(channel, ms) { post_postgres.move_cursor(db, channel, ms) },
    floor: fn() { restored_postgres.floor(db) },
  )
}

/// A one-time code for this person. It replaces their open one.
pub fn issue_code(store: Store, person_id: String) -> Result(String, Failure) {
  accounts.issue(store, person_id, code_seconds)
}

/// `issue_code` with a life of its own, for tests of an expired code.
pub fn issue_code_for(
  store: Store,
  person_id: String,
  ttl_seconds ttl_seconds: Int,
) -> Result(String, Failure) {
  accounts.issue(store, person_id, ttl_seconds)
}

/// The person that the account belongs to now, `None` for a wrong or old code.
pub fn link(
  store: Store,
  code: String,
  user_id: String,
) -> Result(Option(String), Failure) {
  accounts.link(store, code, user_id)
}

/// `None` for an account that nobody linked.
pub fn person_of(
  store: Store,
  user_id: String,
) -> Result(Option(String), Failure) {
  store.person_of(user_id)
}

/// Also drops the open code of the person.
pub fn unlink(store: Store, person_id: String) -> Result(Nil, Failure) {
  store.unlink(person_id)
}

/// Whether the post was seen before, with or without a result.
pub fn is_handled(store: Store, post_id: String) -> Result(Bool, Failure) {
  store.is_handled(post_id)
}

/// Keeps a post that has no result to wait for.
pub fn handled(
  store: Store,
  post_id: String,
  channel_id: String,
  user_id: String,
) -> Result(Nil, Failure) {
  store.handled(post_id, channel_id, user_id)
}

/// Keeps a post that became the message `sequence` of a session.
pub fn accepted(
  store: Store,
  post_id: String,
  channel_id: String,
  user_id: String,
  person_id: String,
  session_id: String,
  sequence: Int,
) -> Result(Nil, Failure) {
  store.accepted(ports.Message(
    post_id:,
    channel_id:,
    user_id:,
    person_id:,
    session_id:,
    sequence:,
    card: option.None,
  ))
}

/// Messages whose result was not delivered yet, the oldest first.
pub fn pending(store: Store) -> Result(List(Message), Failure) {
  store.pending()
}

/// Posts whose last card has an approval id that begins with `prefix`.
pub fn cards(
  store: Store,
  user_id: String,
  channel_id: String,
  prefix: String,
) -> Result(List(Message), Failure) {
  store.cards(user_id, channel_id, prefix)
}

/// Nothing is left to deliver for this post.
pub fn done(store: Store, post_id: String) -> Result(Nil, Failure) {
  store.done(post_id)
}

/// Keeps which question the person saw last for this post.
pub fn card_sent(
  store: Store,
  post_id: String,
  approval_id: String,
  action_digest: String,
) -> Result(Nil, Failure) {
  store.card_sent(post_id, approval_id, action_digest)
}

/// Milliseconds, 0 for a new channel; never before `floor`.
pub fn cursor(store: Store, channel_id: String) -> Result(Int, Failure) {
  store.cursor(channel_id)
}

/// A cursor never goes back.
pub fn move_cursor(
  store: Store,
  channel_id: String,
  cursor_ms: Int,
) -> Result(Nil, Failure) {
  store.move_cursor(channel_id, cursor_ms)
}

/// What `restored` did.
pub type Restored {
  Restored(codes: Int, links: Int, posts: Int)
}

/// Drops every link code and every link of an account, closes every post that
/// waits for a result and lets no post written before now be read again.
/// `overlap_ms` is how far the reader looks back behind a cursor. A repeat only
/// moves the floor forward. For a restored database, by the installation itself.
pub fn restored(
  db: pog.Connection,
  overlap_ms overlap_ms: Int,
) -> Result(Restored, Failure) {
  restored_postgres.restored(db, overlap_ms)
  |> result.map(fn(counts) {
    Restored(codes: counts.0, links: counts.1, posts: counts.2)
  })
}

/// The floor of the last restore in milliseconds, 0 without one. A post written
/// more than the overlap before it must not be read, also when it was edited
/// since.
pub fn floor(store: Store) -> Result(Int, Failure) {
  store.floor()
}

/// What a person asks for in a direct message.
pub type Command {
  Link(code: String)
  Approve(code: String)
  Deny(code: String)
  Message
}

/// A command is its word and a code, and nothing else.
pub fn command(text: String) -> Command {
  let words =
    text
    |> string.replace("\n", " ")
    |> string.replace("\t", " ")
    |> string.split(" ")
    |> list.filter(fn(word) { word != "" })
  case words {
    [word, code] ->
      case string.lowercase(word) {
        "link" -> Link(code)
        "approve" -> Approve(code)
        "deny" -> Deny(code)
        _ -> Message
      }
    _ -> Message
  }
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

/// The text as Mattermost takes it.
pub const limit = markdown.limit

/// A block that shows the text as it is: no links, images or mentions of it
/// work.
pub const code_block = markdown.code_block

/// A channel that the bot is in. `last_post_at` is in milliseconds.
pub type Channel {
  /// `kind` "D" is a direct channel of two accounts.
  Channel(id: String, kind: String, name: String, last_post_at: Int)
}

/// A post as Mattermost holds it now. Times are in milliseconds; `delete_at` is
/// 0 unless it was deleted.
pub type Post {
  /// `kind` is empty for a post of a person.
  Post(
    id: String,
    user_id: String,
    message: String,
    kind: String,
    create_at: Int,
    delete_at: Int,
  )
}

/// It never holds the token or a body.
pub type ApiFailure {
  Refused(status: Int)
  NoReply(ffi.HttpFailure)
  ReplyTooLong(bytes: Int)
  ReplyNotText
  UnexpectedReply(json.DecodeError)
  UnexpectedId(id: String)
}

/// Why, in words for the log.
pub fn api_failure_to_string(failure: ApiFailure) -> String {
  case failure {
    Refused(status:) -> "status " <> int.to_string(status)
    NoReply(ffi.HttpTimeout) -> "timeout"
    NoReply(ffi.HttpTls) -> "TLS was refused"
    NoReply(ffi.HttpUnreachable) -> "unreachable"
    NoReply(ffi.HttpBroken) -> "broken connection"
    ReplyTooLong(bytes: _) -> "the reply is too long"
    ReplyNotText -> "the reply is not text"
    UnexpectedReply(_) -> "an unexpected reply"
    UnexpectedId(id: _) -> "an id with unexpected characters"
  }
}

fn api_failure(failure: rest.Failure) -> ApiFailure {
  case failure {
    rest.Refused(status:) -> Refused(status:)
    rest.NoReply(failure) -> NoReply(failure)
    rest.TooLong(bytes:) -> ReplyTooLong(bytes:)
    rest.NotText -> ReplyNotText
  }
}

/// The calls of the bot.
pub type Api {
  Api(
    me: fn() -> Result(String, ApiFailure),
    channels: fn() -> Result(List(Channel), ApiFailure),
    /// Posts of a channel changed since this time in milliseconds.
    posts: fn(String, Int) -> Result(List(Post), ApiFailure),
    /// Channel and message.
    send: fn(String, String) -> Result(Nil, ApiFailure),
  )
}

/// The REST API v4 at this address, with the token of the bot.
pub fn http(url: String, token: String) -> Api {
  let base = url <> "/api/v4"
  Api(
    me: fn() {
      read(base <> "/users/me", token, decode.at(["id"], decode.string))
    },
    channels: fn() {
      read(base <> "/users/me/channels", token, decode.list(channel_decoder()))
    },
    posts: fn(channel_id, since) {
      // The id goes into the address.
      use id <- result.try(identifier(channel_id))
      let path = "/channels/" <> id <> "/posts?since=" <> int.to_string(since)
      read(base <> path, token, posts_decoder())
    },
    send: fn(channel_id, message) {
      json.object([
        #("channel_id", json.string(channel_id)),
        #("message", json.string(message)),
      ])
      |> json.to_string
      |> rest.post(base <> "/posts", token, _)
      |> result.replace(Nil)
      |> result.map_error(api_failure)
    },
  )
}

fn read(
  url: String,
  token: String,
  decoder: Decoder(a),
) -> Result(a, ApiFailure) {
  use body <- result.try(rest.get(url, token) |> result.map_error(api_failure))
  decoded(body, decoder)
}

fn identifier(id: String) -> Result(String, ApiFailure) {
  let safe =
    string.to_graphemes(id)
    |> list.all(fn(letter) {
      string.contains("abcdefghijklmnopqrstuvwxyz0123456789", letter)
    })
  case safe && id != "" {
    True -> Ok(id)
    False -> Error(UnexpectedId(id:))
  }
}

fn decoded(body: String, decoder: Decoder(a)) -> Result(a, ApiFailure) {
  json.parse(body, decoder) |> result.map_error(UnexpectedReply)
}

fn channel_decoder() -> Decoder(Channel) {
  use id <- decode.field("id", decode.string)
  use kind <- decode.field("type", decode.string)
  use name <- decode.field("name", decode.string)
  use last_post_at <- decode.field("last_post_at", decode.int)
  decode.success(Channel(id:, kind:, name:, last_post_at:))
}

fn posts_decoder() -> Decoder(List(Post)) {
  let post = {
    use id <- decode.field("id", decode.string)
    use user_id <- decode.field("user_id", decode.string)
    use message <- decode.field("message", decode.string)
    use kind <- decode.field("type", decode.string)
    use create_at <- decode.field("create_at", decode.int)
    use delete_at <- decode.field("delete_at", decode.int)
    decode.success(Post(id:, user_id:, message:, kind:, create_at:, delete_at:))
  }
  // `posts` also holds the older roots of threads; `order` names the answer.
  use order <- decode.field("order", decode.list(decode.string))
  use posts <- decode.field("posts", decode.dict(decode.string, post))
  decode.success(list.filter_map(order, dict.get(posts, _)))
}
