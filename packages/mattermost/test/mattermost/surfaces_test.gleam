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

/// Two services may number their posts alike.
pub fn the_same_post_id_on_two_chats_is_two_posts_test() -> Nil {
  use _, database <- database.with_store
  let slack = mattermost.postgres(database, mattermost.on_slack)
  let discord = mattermost.postgres(database, mattermost.on_discord)
  let #(here, there, post) = #(
    database.fresh(),
    database.fresh(),
    database.fresh(),
  )
  let keep = fn(surface, channel) {
    let kept = delivered.Kept(post, channel, channel, "hello", [])
    let assert Ok(Nil) = delivered.keep(database, surface, kept, settle_ms: 0)
    Nil
  }
  let read = fn(surface, channel) {
    delivered.posts(
      database,
      surface,
      fn(id, _, _, _, _, _, _) { id },
      fn(_, _, _) { Nil },
    )(channel, 0)
  }
  keep(surface.Slack, here)
  keep(surface.Discord, there)
  assert read(surface.Slack, here) == Ok([post])
  assert read(surface.Discord, there) == Ok([post])
  let assert Ok(Nil) = mattermost.accepted(slack, post, here, here, "p", "s", 1)
  // What happened on one chat says nothing about the other.
  assert mattermost.is_handled(discord, post) == Ok(False)
  assert read(surface.Discord, there) == Ok([post])
  let assert Ok(Nil) =
    mattermost.accepted(discord, post, there, there, "q", "t", 1)
  let assert Ok(Nil) = mattermost.card_sent(discord, post, "send:2", "digest")
  let assert Ok(Nil) = mattermost.part_sent(discord, post, 3)
  let assert Ok(Nil) = mattermost.done(discord, post)
  assert mattermost.sent_parts(slack, post) == Ok(0)
  assert mattermost.cards(slack, here, here, "send:2") == Ok([])
  let assert Ok(pending) = mattermost.pending(slack)
  assert list.any(pending, fn(message) { message.post_id == post })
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

/// Other tables name a room by its id alone, so the id stays with the chat that
/// saw it first: another chat changes nothing of it and takes it for no direct
/// channel.
pub fn a_room_id_stays_with_the_chat_that_saw_it_first_test() -> Nil {
  use _, database <- database.with_store
  let slack = mattermost.postgres(database, mattermost.on_slack)
  let #(id, person, account) = #(
    database.fresh(),
    database.fresh(),
    database.fresh(),
  )
  let ours = rooms.Listed(id:, name: "dev", private: False)
  assert rooms.see(database, mattermost.on_mattermost, [ours]) == Ok(Nil)
  assert rooms.allow(database, id, None) == Ok(True)
  let theirs = rooms.Listed(id:, name: "other", private: True)
  assert rooms.see(database, mattermost.on_slack, [theirs]) == Ok(Nil)
  assert rooms.see(database, mattermost.on_slack, []) == Ok(Nil)
  let assert Ok(listed) = rooms.list(database)
  let assert Ok(room) = list.find(listed, fn(room) { room.id == id })
  assert room.allowed && room.surface == "mattermost" && room.name == "dev"
  let assert Ok(code) = mattermost.issue_code(slack, person)
  let assert Ok(Some(_)) = mattermost.link(slack, code, account)
  let assert Ok(Nil) =
    mattermost.accepted(slack, database.fresh(), id, account, person, "s", 1)
  assert mattermost.chat_of(slack, person) == Ok(None)
}
