//// Two chats of one installation: the same id means something else on each.

import gleam/list
import gleam/option.{None, Some}
import mattermost
import mattermost/database
import mattermost/delivered
import mattermost/ports.{Held}
import mattermost/surface
import mattermost_rooms as rooms

pub fn a_person_has_an_account_on_each_chat_test() -> Nil {
  use _, database <- database.with_store
  let telegram = mattermost.postgres(database, mattermost.on_telegram)
  let whatsapp = mattermost.postgres(database, mattermost.on_whatsapp)
  let #(ann, bob) = #(database.fresh(), database.fresh())
  let #(number, other) = #(database.fresh(), database.fresh())
  let link = fn(store, person, account) {
    let assert Ok(code) = mattermost.issue_code(store, person)
    assert mattermost.link(store, code, account) == Ok(Some(person))
  }
  link(telegram, ann, number)
  // The phone of another person is the number of the account of the first.
  assert mattermost.person_of(whatsapp, number) == Ok(None)
  link(whatsapp, bob, number)
  link(whatsapp, ann, other)
  assert mattermost.person_of(telegram, number) == Ok(Some(ann))
  assert mattermost.person_of(whatsapp, number) == Ok(Some(bob))
  assert mattermost.unlink(telegram, ann) == Ok(Nil)
  assert mattermost.person_of(telegram, number) == Ok(None)
  assert mattermost.person_of(whatsapp, other) == Ok(Some(ann))
}

pub fn the_posts_of_a_channel_stay_on_their_chat_test() -> Nil {
  use _, database <- database.with_store
  let telegram = mattermost.postgres(database, mattermost.on_telegram)
  let whatsapp = mattermost.postgres(database, mattermost.on_whatsapp)
  let #(channel, post) = #(database.fresh(), database.fresh())
  let kept = delivered.Kept(post, channel, channel, "hello", [])
  let assert Ok(Nil) =
    delivered.keep(database, surface.Telegram, kept, settle_ms: 0)
  let read = fn(surface) {
    delivered.posts(
      database,
      surface,
      fn(id, _, _, _, _, _, _) { id },
      fn(_, _, _) { Nil },
    )(channel, 0)
  }
  assert read(surface.Telegram) == Ok([post])
  assert read(surface.WhatsApp) == Ok([])
  assert mattermost.move_cursor(telegram, channel, 9) == Ok(Nil)
  assert mattermost.cursor(whatsapp, channel) == Ok(0)
  let hold = fn(store) {
    let assert Ok(Held(wait:, ..)) =
      mattermost.hold(store, channel, mattermost.sign_in, seen_ms: 1)
    wait == mattermost.begun
  }
  assert hold(telegram)
  assert hold(whatsapp)
  let assert Ok(Nil) =
    mattermost.accepted(telegram, post, channel, channel, "p", "s", 1)
  let is_pending = fn(store) {
    let assert Ok(pending) = mattermost.pending(store)
    list.any(pending, fn(message) { message.post_id == post })
  }
  assert is_pending(telegram)
  assert !is_pending(whatsapp)
  let assert Ok(Nil) = mattermost.card_sent(telegram, post, "send:1", "digest")
  assert mattermost.cards(whatsapp, channel, channel, "send:1") == Ok([])
}

pub fn a_pass_over_one_chat_holds_up_no_other_test() -> Nil {
  use _, database <- database.with_store
  let slack = mattermost.postgres(database, mattermost.on_slack)
  let discord = mattermost.postgres(database, mattermost.on_discord)
  let assert Ok(Nil) =
    mattermost.alone(slack, database.fresh(), 60_000, fn(still_mine) {
      let assert Ok(Nil) =
        mattermost.alone(discord, database.fresh(), 60_000, fn(also) {
          assert also()
        })
      assert still_mine()
    })
  Nil
}

pub fn the_channels_of_one_chat_do_not_close_those_of_another_test() -> Nil {
  use _, database <- database.with_store
  let id = database.fresh()
  let room = rooms.Listed(id:, name: "dev", private: False)
  assert rooms.see(database, mattermost.on_mattermost, [room]) == Ok(Nil)
  assert rooms.allow(database, id, None) == Ok(True)
  assert rooms.see(database, mattermost.on_slack, []) == Ok(Nil)
  let assert Ok(listed) = rooms.list(database)
  let assert Ok(room) = list.find(listed, fn(room) { room.id == id })
  assert room.allowed && room.surface == "mattermost"
}
