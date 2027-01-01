//// A renewal of the claim also gives a new token, so a turn may outlast the
//// one that it began with.

import gleam/option.{None}
import hub/clock
import hub/context.{Context}
import hub/support
import identity
import sessions

pub fn a_renewed_token_outlasts_the_first_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let session = support.fresh("long")
  let turn = support.claimed(context, session)
  let at = fn(later: Int) {
    let now = clock.unix_seconds()
    Context(..context, clock: identity.clock(fn() { now + later }))
  }
  let assert #(200, body) =
    support.call(at(600), turn, turn.token, "renew", "renew", [])
  let token = support.text_of(body, "token")
  let history = fn(context, token) {
    support.call(context, turn, token, "history", "history", []).0
  }
  // The first token has run out, the new one has not.
  assert history(at(1200), turn.token) == 401
  assert history(at(1200), token) == 200
  assert support.call(at(1200), turn, turn.token, "renew", "renew", []).0 == 401
  // A turn that no claim holds gives none.
  let assert Ok(_) =
    sessions.stop_turn(context.turns, session, turn_id: turn.id)
  assert support.call(at(600), turn, token, "renew", "renew", []).0 == 409
}
