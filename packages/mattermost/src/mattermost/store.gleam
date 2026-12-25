//// The store of the module over PostgreSQL. Of a link code the tables hold only
//// the digest.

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
