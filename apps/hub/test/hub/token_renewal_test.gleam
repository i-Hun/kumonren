//// A renewal of the claim also gives a new token, so a turn may outlast the
//// one that it began with.

import gleam/option.{None}
import gleam/string
import hub/clock
import hub/context.{Context}
import hub/mattermost_shared_support as chat
import hub/support
import identity
import mattermost_rooms as rooms
import sessions
import wisp/simulate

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
  // The turn token alone, or with a wrong engine token, renews only the lease.
  let running = "{\"state\":\"running\"}"
  assert support.call(at(600), turn, turn.token, "renew", "renew", [])
    == #(200, running)
  assert renew(at(600), turn, turn.token, "wrong") == #(200, running)
  let assert #(200, body) =
    renew(at(600), turn, turn.token, support.engine_token)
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
  assert renew(at(600), turn, token, support.engine_token).0 == 409
}

pub fn a_thread_no_longer_shared_gets_no_token_test() -> Nil {
  use shared <- chat.shared
  let person = chat.person(shared, True)
  let marker = support.fresh("marker")
  chat.pass(shared, [chat.post(person, "", "@kumonren " <> marker)])
  let #(turn, _) = chat.claim(shared, marker)
  let ask = fn() {
    renew(shared.hub.context, turn, turn.token, support.engine_token)
  }
  assert string.contains(ask().1, "\"token\"")
  let assert Ok(True) = rooms.disallow(shared.hub.database, shared.room.id)
  assert ask() == #(200, "{\"state\":\"running\"}")
}

fn renew(
  context: context.Context,
  turn: support.Turn,
  token: String,
  engine_token: String,
) -> #(Int, String) {
  let path = "/internal/v1/turns/" <> turn.id <> "/renew"
  support.post(path, token, "renew", [])
  |> simulate.header("x-kumonren-engine-token", engine_token)
  |> support.send(context, _)
}
