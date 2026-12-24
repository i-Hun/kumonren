//// Mattermost as a surface of the personal agent: its API, the links of
//// accounts to people and the posts that were handled.

import gleam/dict
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/list
import gleam/option.{type Option, None}
import gleam/result
import gleam/string
import mattermost/accounts/handler as accounts
import mattermost/accounts/postgres as account_postgres
import mattermost/hold/postgres as hold_postgres
import mattermost/ports
import mattermost/posts/postgres as post_postgres
import mattermost/rest
import mattermost/restored/postgres as restored_postgres
import mattermost/text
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
pub const message_limit = text.message_limit

/// The text as Mattermost takes it.
pub const limit = text.limit

/// A block that shows the text as it is: nothing in it is a link or an image.
pub const code_block = text.code_block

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
    hold: fn(channel, reason, ms) {
      hold_postgres.hold(db, channel, reason, ms)
    },
    held: hold_postgres.held(db, _),
    release: hold_postgres.release(db, _),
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
    card: None,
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

/// Why the posts of a channel wait, `sign_in` or `no_answer`.
pub type Reason =
  ports.Reason

pub type Hold =
  ports.Hold

pub type Held =
  ports.Held

pub const sign_in = ports.SignIn

pub const no_answer = ports.NoAnswer

/// The posts of this channel wait. `is_new` when it did not wait for this reason
/// before, so that the bot says it once; `seconds` count from then.
pub fn hold(
  store: Store,
  channel_id: String,
  reason: Reason,
  seen_ms seen_ms: Int,
) -> Result(Held, Failure) {
  store.hold(channel_id, reason, seen_ms)
}

pub fn held(store: Store, channel_id: String) -> Result(Option(Hold), Failure) {
  store.held(channel_id)
}

pub fn release(store: Store, channel_id: String) -> Result(Nil, Failure) {
  store.release(channel_id)
}

/// What `restored` did.
pub type Restored {
  Restored(codes: Int, links: Int, posts: Int)
}

/// Drops every link code and every link of an account, closes every post that
/// waits for a result, forgets which channels wait and lets no post written
/// before now be read again. `overlap_ms` is how far the reader looks back behind
/// a cursor. A repeat only moves the floor forward. For a restored database, by
/// the installation itself.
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

/// Why, in words for the log.
pub const api_failure_to_string = rest.failure_to_string

/// The calls of the bot.
pub type Api {
  Api(
    me: fn() -> Result(String, ApiFailure),
    channels: fn() -> Result(List(Channel), ApiFailure),
    /// Posts of a channel changed since this time in milliseconds.
    posts: fn(String, Int) -> Result(List(Post), ApiFailure),
    /// Channel, message and the ids of up to `post_files` uploaded files.
    send: fn(String, String, List(String)) -> Result(Nil, ApiFailure),
    /// The content of a file; `None` if the bot cannot have it.
    file: fn(String) -> Result(Option(BitArray), ApiFailure),
    /// Channel, name and content; the id for `send`.
    upload: fn(String, String, BitArray) -> Result(String, ApiFailure),
  )
}

/// The REST API v4 at this address, with the token of the bot.
pub fn http(url: String, token: String) -> Api {
  let base = url <> "/api/v4"
  Api(
    me: fn() {
      rest.read(base <> "/users/me", token, decode.at(["id"], decode.string))
    },
    channels: fn() {
      decode.list(channel_decoder())
      |> rest.read(base <> "/users/me/channels", token, _)
    },
    posts: fn(channel_id, since) {
      // The id goes into the address.
      use id <- result.try(rest.identifier(channel_id))
      let path = "/channels/" <> id <> "/posts?since=" <> int.to_string(since)
      rest.read(base <> path, token, posts_decoder())
    },
    send: fn(channel_id, message, files) {
      rest.send(base, token, channel_id, message, files)
    },
    file: fn(file_id) {
      use id <- result.try(rest.identifier(file_id))
      rest.get_file(base <> "/files/" <> id, token)
    },
    upload: fn(channel_id, name, content) {
      rest.upload(base, token, channel_id, name, content)
    },
  )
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
    use files <- decode.then(files_decoder())
    decode.success(Post(
      id:,
      user_id:,
      message:,
      kind:,
      create_at:,
      delete_at:,
      files:,
    ))
  }
  // `posts` also holds the older roots of threads; `order` names the answer.
  use order <- decode.field("order", decode.list(decode.string))
  use posts <- decode.field("posts", decode.dict(decode.string, post))
  decode.success(list.filter_map(order, dict.get(posts, _)))
}

/// A post without files has none of these fields, or null in them.
fn files_decoder() -> Decoder(List(File)) {
  let file = {
    use id <- decode.field("id", decode.string)
    use name <- decode.field("name", decode.string)
    use bytes <- decode.field("size", decode.int)
    decode.success(File(id:, name:, bytes:))
  }
  decode.optionally_at(
    ["metadata", "files"],
    None,
    decode.optional(decode.list(file)),
  )
  |> decode.map(option.unwrap(_, []))
}
