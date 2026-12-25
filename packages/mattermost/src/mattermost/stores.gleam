//// The store of the bot in PostgreSQL, put together from the slices.

import mattermost/accounts/postgres as account_postgres
import mattermost/hold/postgres as hold_postgres
import mattermost/ports
import mattermost/posts/postgres as post_postgres
import mattermost/restored/postgres as restored_postgres
import pog

/// Every function of the store, on this pool.
pub fn postgres(db: pog.Connection) -> ports.Store {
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
