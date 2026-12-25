//// The store of the module over PostgreSQL. Of a link code the tables hold only
//// the digest.

import gleam/option.{type Option, None}
import mattermost/accounts/postgres as accounts
import mattermost/hold/postgres as holds
import mattermost/ports
import mattermost/posts/postgres as posts
import mattermost/restored/postgres as restored
import pog

pub fn postgres(db: pog.Connection) -> ports.Store {
  ports.Store(
    add_code: fn(person, digest, ttl) {
      accounts.add_code(db, person, digest, ttl)
    },
    link: fn(digest, user) { accounts.link(db, digest, user) },
    person_of: accounts.person_of(db, _),
    unlink: accounts.unlink(db, _),
    is_handled: posts.is_handled(db, _),
    handled: fn(post, channel, user) { posts.handled(db, post, channel, user) },
    accepted: posts.accepted(db, _),
    pending: fn() { posts.pending(db) },
    cards: fn(user, channel, prefix) { posts.cards(db, user, channel, prefix) },
    done: posts.done(db, _),
    card_sent: fn(post, approval, digest) {
      posts.card_sent(db, post, approval, digest)
    },
    cursor: posts.cursor(db, _),
    move_cursor: fn(channel, ms) { posts.move_cursor(db, channel, ms) },
    floor: fn() { restored.floor(db) },
    hold: fn(channel, reason, ms) { holds.hold(db, channel, reason, ms) },
    held: holds.held(db, _),
    release: holds.release(db, _),
  )
}

/// `None` for an account that nobody linked.
pub fn person_of(
  from: ports.Store,
  user_id: String,
) -> Result(Option(String), ports.Failure) {
  from.person_of(user_id)
}

/// Also drops the open code of the person.
pub fn unlink(
  from: ports.Store,
  person_id: String,
) -> Result(Nil, ports.Failure) {
  from.unlink(person_id)
}

/// Whether the post was seen before, with or without a result.
pub fn is_handled(
  from: ports.Store,
  post_id: String,
) -> Result(Bool, ports.Failure) {
  from.is_handled(post_id)
}

/// Keeps a post that has no result to wait for.
pub fn handled(
  from: ports.Store,
  post_id: String,
  channel_id: String,
  user_id: String,
) -> Result(Nil, ports.Failure) {
  from.handled(post_id, channel_id, user_id)
}

/// Keeps a post that became the message `sequence` of a session.
pub fn accepted(
  from: ports.Store,
  post_id: String,
  channel_id: String,
  user_id: String,
  person_id: String,
  session_id: String,
  sequence: Int,
) -> Result(Nil, ports.Failure) {
  from.accepted(ports.Message(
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
pub fn pending(
  from: ports.Store,
) -> Result(List(ports.Message), ports.Failure) {
  from.pending()
}

/// Posts whose last card has an approval id that begins with `prefix`.
pub fn cards(
  from: ports.Store,
  user_id: String,
  channel_id: String,
  prefix: String,
) -> Result(List(ports.Message), ports.Failure) {
  from.cards(user_id, channel_id, prefix)
}

/// Nothing is left to deliver for this post.
pub fn done(from: ports.Store, post_id: String) -> Result(Nil, ports.Failure) {
  from.done(post_id)
}

/// Keeps which question the person saw last for this post.
pub fn card_sent(
  from: ports.Store,
  post_id: String,
  approval_id: String,
  action_digest: String,
) -> Result(Nil, ports.Failure) {
  from.card_sent(post_id, approval_id, action_digest)
}

/// Milliseconds, 0 for a new channel; never before `floor`.
pub fn cursor(
  from: ports.Store,
  channel_id: String,
) -> Result(Int, ports.Failure) {
  from.cursor(channel_id)
}

/// A cursor never goes back.
pub fn move_cursor(
  from: ports.Store,
  channel_id: String,
  cursor_ms: Int,
) -> Result(Nil, ports.Failure) {
  from.move_cursor(channel_id, cursor_ms)
}

/// What the bot said about the posts of this channel that wait.
pub fn held(
  from: ports.Store,
  channel_id: String,
) -> Result(Option(ports.Hold), ports.Failure) {
  from.held(channel_id)
}

pub fn release(
  from: ports.Store,
  channel_id: String,
) -> Result(Nil, ports.Failure) {
  from.release(channel_id)
}
