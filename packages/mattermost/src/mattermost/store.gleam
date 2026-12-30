//// The store of the module over PostgreSQL, and the steps that the module takes
//// on it. Of a link code the tables hold only the digest.

import gleam/option.{type Option, None}
import gleam/result
import mattermost/accounts/handler
import mattermost/accounts/postgres as accounts
import mattermost/hold/postgres as holds
import mattermost/pass/postgres as passes
import mattermost/ports
import mattermost/posts/postgres as posts
import mattermost/restored/postgres as restored
import mattermost/surface.{type Surface}
import pog

/// What belongs to one chat. Its ids mean nothing on another.
pub fn postgres(database: pog.Connection, surface: Surface) -> ports.Store {
  let surface = surface.conversation(surface)
  ports.Store(
    add_code: fn(person, digest, ttl) {
      accounts.add_code(database, person, digest, ttl)
    },
    link: fn(digest, user) { accounts.link(database, surface, digest, user) },
    person_of: accounts.person_of(database, surface, _),
    unlink: accounts.unlink(database, surface, _),
    is_handled: posts.is_handled(database, _, surface),
    handled: fn(post, channel, user) {
      posts.handled(database, post, channel, user, surface)
    },
    accepted: posts.accepted(database, _, surface),
    pending: fn() { posts.pending(database, surface) },
    brought: fn(session, opened, taken) {
      posts.brought(database, session, opened, taken)
    },
    cards: fn(user, channel, prefix) {
      posts.cards(database, user, channel, prefix, surface)
    },
    done: posts.done(database, _, surface),
    card_sent: fn(post, approval, digest) {
      posts.card_sent(database, post, approval, digest, surface)
    },
    sent_parts: posts.sent_parts(database, _, surface),
    part_sent: fn(post, count) {
      posts.part_sent(database, post, count, surface)
    },
    cursor: posts.cursor(database, surface, _),
    move_cursor: fn(channel, ms) {
      posts.move_cursor(database, surface, channel, ms)
    },
    floor: fn() { restored.floor(database) },
    hold: fn(channel, reason, ms) {
      holds.hold(database, surface, channel, reason, ms)
    },
    held: holds.held(database, surface, _),
    release: holds.release(database, surface, _),
    take_pass: fn(holder, ms) { passes.take(database, surface, holder, ms) },
    keep_pass: fn(holder, ms) { passes.keep(database, holder, ms) },
    leave_pass: passes.leave(database, _),
    chat_of: posts.chat_of(database, surface, _),
  )
}

pub fn link(
  store: ports.Store,
  code: String,
  user_id: String,
) -> Result(Option(String), ports.Failure) {
  handler.link(store, code, user_id)
}

pub fn person_of(
  store: ports.Store,
  user_id: String,
) -> Result(Option(String), ports.Failure) {
  store.person_of(user_id)
}

pub fn unlink(
  store: ports.Store,
  person_id: String,
) -> Result(Nil, ports.Failure) {
  store.unlink(person_id)
}

pub fn floor(store: ports.Store) -> Result(Int, ports.Failure) {
  store.floor()
}

pub fn is_handled(
  store: ports.Store,
  post_id: String,
) -> Result(Bool, ports.Failure) {
  store.is_handled(post_id)
}

pub fn handled(
  store: ports.Store,
  post_id: String,
  channel_id: String,
  user_id: String,
) -> Result(Nil, ports.Failure) {
  store.handled(post_id, channel_id, user_id)
}

pub fn accepted(
  store: ports.Store,
  post_id: String,
  channel_id: String,
  user_id: String,
  person_id: String,
  session_id: String,
  sequence: Int,
) -> Result(Nil, ports.Failure) {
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

pub fn brought(
  store: ports.Store,
  session_id: String,
  opened: Int,
  taken: List(Int),
) -> Result(Bool, ports.Failure) {
  store.brought(session_id, opened, taken)
}

pub fn pending(
  store: ports.Store,
) -> Result(List(ports.Message), ports.Failure) {
  store.pending()
}

pub fn cards(
  store: ports.Store,
  user_id: String,
  channel_id: String,
  prefix: String,
) -> Result(List(ports.Message), ports.Failure) {
  store.cards(user_id, channel_id, prefix)
}

pub fn done(store: ports.Store, post_id: String) -> Result(Nil, ports.Failure) {
  store.done(post_id)
}

pub fn card_sent(
  store: ports.Store,
  post_id: String,
  approval_id: String,
  action_digest: String,
) -> Result(Nil, ports.Failure) {
  store.card_sent(post_id, approval_id, action_digest)
}

pub fn sent_parts(
  store: ports.Store,
  post_id: String,
) -> Result(Int, ports.Failure) {
  store.sent_parts(post_id)
}

pub fn part_sent(
  store: ports.Store,
  post_id: String,
  count: Int,
) -> Result(Nil, ports.Failure) {
  store.part_sent(post_id, count)
}

pub fn cursor(
  store: ports.Store,
  channel_id: String,
) -> Result(Int, ports.Failure) {
  store.cursor(channel_id)
}

pub fn move_cursor(
  store: ports.Store,
  channel_id: String,
  cursor_ms: Int,
) -> Result(Nil, ports.Failure) {
  store.move_cursor(channel_id, cursor_ms)
}

pub fn held(
  store: ports.Store,
  channel_id: String,
) -> Result(Option(ports.Hold), ports.Failure) {
  store.held(channel_id)
}

pub fn release(
  store: ports.Store,
  channel_id: String,
) -> Result(Nil, ports.Failure) {
  store.release(channel_id)
}

/// Runs `pass` unless another hub runs one now. `keep` renews the lease and
/// says whether it is still ours, so ask it before each message. A pass that
/// crashes or stops leaves the lease to run out.
pub fn alone(
  store: ports.Store,
  holder: String,
  lease_ms: Int,
  pass: fn(fn() -> Bool) -> Nil,
) -> Result(Nil, ports.Failure) {
  use taken <- result.try(store.take_pass(holder, lease_ms))
  case taken {
    False -> Ok(Nil)
    True -> {
      pass(fn() { store.keep_pass(holder, lease_ms) == Ok(True) })
      store.leave_pass(holder)
    }
  }
}

/// The account and the direct channel to write to a person who did not write
/// now, and when they last wrote there; none while they are not linked.
pub fn chat_of(
  store: ports.Store,
  person_id: String,
) -> Result(Option(#(String, String, Int)), ports.Failure) {
  store.chat_of(person_id)
}
