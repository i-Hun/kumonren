import gleam/list
import gleam/option.{None, Some}
import mattermost
import mattermost/database
import mattermost/database/sql
import mattermost/ports
import mattermost_notice
import pog

fn mine(store: mattermost.Store, post: String) -> List(mattermost.Message) {
  let assert Ok(pending) = mattermost.pending(store)
  list.filter(pending, fn(message) { message.post_id == post })
}

pub fn a_handled_post_stays_handled_test() -> Nil {
  use store, _ <- database.with_store
  let post = database.fresh()
  assert mattermost.is_handled(store, post) == Ok(False)
  assert mattermost.handled(store, post, "c", "u") == Ok(Nil)
  assert mattermost.handled(store, post, "c", "u") == Ok(Nil)
  assert mattermost.is_handled(store, post) == Ok(True)
  assert mine(store, post) == []
}

pub fn a_message_is_pending_until_it_is_done_test() -> Nil {
  use store, _ <- database.with_store
  let #(post, channel, user) = #(
    database.fresh(),
    database.fresh(),
    database.fresh(),
  )
  let assert Ok(Nil) =
    mattermost.accepted(store, post, channel, user, "p", "s", 3)
  let assert [message] = mine(store, post)
  assert message.sequence == 3
  assert message.card == None
  let id = "send:" <> database.fresh()
  let assert Ok(Nil) = mattermost.card_sent(store, post, id, "digest")
  let assert [ports.Message(card: Some(card), ..)] =
    mattermost_cards(store, user, channel, id)
  assert card == ports.Card(id, "digest")
  assert mattermost_cards(store, database.fresh(), channel, id) == []
  assert mattermost_cards(store, user, database.fresh(), id) == []
  assert mattermost.done(store, post) == Ok(Nil)
  assert mine(store, post) == []
  // An answer to an old card still finds it.
  assert list.length(mattermost_cards(store, user, channel, id)) == 1
}

fn mattermost_cards(
  store: mattermost.Store,
  user: String,
  channel: String,
  prefix: String,
) -> List(mattermost.Message) {
  let assert Ok(cards) = mattermost.cards(store, user, channel, prefix)
  cards
}

pub fn a_cursor_only_moves_forward_test() -> Nil {
  use store, _ <- database.with_store
  let channel = database.fresh()
  assert mattermost.cursor(store, channel) == Ok(0)
  assert mattermost.move_cursor(store, channel, 20) == Ok(Nil)
  assert mattermost.move_cursor(store, channel, 10) == Ok(Nil)
  assert mattermost.cursor(store, channel) == Ok(20)
}

/// A post that the chat has refused for an hour.
fn refused(
  run: fn(mattermost.Store, pog.Connection, String, fn() -> Int) -> Nil,
) -> Nil {
  use store, connection <- database.with_store
  let post = database.fresh()
  let assert Ok(Nil) = mattermost.accepted(store, post, "c", "u", "p", "s", 1)
  let refuse = fn() {
    let assert Ok(seconds) = mattermost_notice.not_taken(store, post, None)
    seconds
  }
  assert refuse() == 0
  let assert Ok(_) = sql.age_failure(connection, post)
  assert refuse() >= 3600
  run(store, connection, post, refuse)
}

pub fn the_time_of_refusals_starts_again_after_a_send_that_went_test() -> Nil {
  use store, connection, post, refuse <- refused
  let assert Ok(Nil) = mattermost.part_sent(store, post, 1)
  assert refuse() == 0
  let assert Ok(_) = sql.age_failure(connection, post)
  let assert Ok(Nil) = mattermost.card_sent(store, post, "id", "digest")
  assert refuse() == 0
}

pub fn the_time_of_refusals_starts_again_after_a_pause_test() -> Nil {
  use _, connection, post, refuse <- refused
  let assert Ok(_) = sql.pause(connection, post)
  assert refuse() == 0
}

pub fn a_card_and_the_answer_after_it_have_times_of_their_own_test() -> Nil {
  use store, _, post, refuse <- refused
  let card = Some(ports.Card("id", "digest"))
  assert mattermost_notice.not_taken(store, post, card) == Ok(0)
  assert refuse() == 0
}
