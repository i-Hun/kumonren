//// Wait identity and delivery across linked chat surfaces.

import exception
import gleam/bool
import gleam/erlang/process
import gleam/json
import gleam/option.{Some}
import hub/context.{type Context, type Mattermost, Context, Mattermost}
import hub/mattermost/home
import hub/mattermost/inbox
import hub/mattermost/poller
import hub/mattermost_card_news_database as database
import hub/mattermost_card_news_test as card
import hub/mattermost_support.{type Hub, type Person, Hub, Sent}
import hub/support
import hub/team_board_support.{type World} as board
import mattermost

pub fn a_wait_resolved_during_authorization_is_not_sent_test() -> Nil {
  use hub, world, owner <- card.with_starter
  let #(id, title) = card.waiting(world)
  let active = fn(person) {
    assert person == owner.id
    let assert #(200, _) =
      board.act(world, id, "accept", board.at(board.revision(world, id)))
    Ok(True)
  }
  let context = Context(..hub.context, is_active: active)
  assert card.poll(Hub(..hub, context:), owner, title) == []
  assert board.status(world, id) == "done"
}

pub fn a_wait_replaced_during_authorization_is_only_sent_on_the_next_pass_test() -> Nil {
  use hub, world, owner <- card.with_starter
  let #(id, title) = card.waiting(world)
  let active = fn(person) {
    assert person == owner.id
    reenter(world, id)
    Ok(True)
  }
  let context = Context(..hub.context, is_active: active)
  assert card.poll(Hub(..hub, context:), owner, title) == []
  let assert [_] = card.poll(hub, owner, title)
  assert card.poll(hub, owner, title) == []
}

pub fn a_late_receipt_cannot_cover_another_claim_at_the_same_entry_time_test() -> Nil {
  use hub, world, owner <- card.with_starter
  let #(id, title) = card.waiting(world)
  let since = entry(hub, id)
  let send = fn() {
    reenter(world, id)
    // Even an identical clock reading on a different claim is a different wait.
    database.set_entry(hub.database, id, since)
    assert entry(hub, id) == since
  }
  let assert [first] = sending(hub, owner, title, send)
  assert card.poll(hub, owner, title) == [first]
  assert card.poll(hub, owner, title) == []
}

pub fn a_late_receipt_cannot_cover_an_entry_one_microsecond_later_test() -> Nil {
  use hub, world, owner <- card.with_starter
  let #(id, title) = card.waiting(world)
  let since = entry(hub, id) / 1000 * 1000 + 1
  database.set_entry(hub.database, id, since)
  let send = fn() {
    // Keep the claim fixed to isolate entry precision within one millisecond.
    database.set_entry(hub.database, id, since + 1)
    assert entry(hub, id) == since + 1
  }
  let assert [first] = sending(hub, owner, title, send)
  assert card.poll(hub, owner, title) == [first]
  assert card.poll(hub, owner, title) == []
}

/// Both bots stay configured while the owner moves from Mattermost to Telegram.
pub fn with_chat_switch(
  hub: Hub,
  owner: Person,
  run: fn(Context, Person, fn() -> Nil) -> Nil,
) -> Nil {
  use telegram, other <- with_telegram(hub, owner)
  let context = both(hub, telegram, record(hub))
  assert home_channel(context, owner) == owner.channel.id
  run(context, other, fn() {
    write_to_telegram(telegram, other)
    assert home_channel(context, owner) == other.channel.id
  })
}

pub fn a_receipt_survives_a_sequential_reroute_to_a_newer_direct_message_test() -> Nil {
  use hub, world, owner <- card.with_starter
  use context, other, switch <- with_chat_switch(hub, owner)
  let #(_, title) = card.waiting(world)
  poller.pass(context)
  let assert [_] = card.news(mattermost_support.said(hub, owner), title)
  assert card.poll(hub, owner, title) == []

  switch()
  poller.pass(context)
  assert card.news(mattermost_support.said(hub, other), title) == []
}

pub fn an_outgoing_receipt_does_not_take_precedence_over_new_inbound_chat_test() -> Nil {
  use hub, world, owner <- card.with_starter
  use telegram, other <- with_telegram(hub, owner)
  let #(_, title) = card.waiting(world)
  let before = mattermost.chat_of(hub.store, owner.id)
  let send = fn(to, text) {
    use <- bool.guard(to != owner.channel.id, Ok(Nil))
    let assert [_] = card.news([text], title)
    write_to_telegram(telegram, other)
    record(hub)(to, text)
  }
  let context = both(hub, telegram, send)
  assert home_channel(context, owner) == owner.channel.id
  let assert [_, bot] = context.chats
  poller.pass_as(context, bot, support.fresh("poll"), lease_ms: 60_000)
  let assert [_] = card.news(mattermost_support.said(hub, owner), title)
  assert mattermost.chat_of(hub.store, owner.id) == before
  assert home_channel(context, owner) == other.channel.id
}

fn reenter(world: World, id: String) -> Nil {
  let note = support.fresh("Recheck totals")
  let assert #(200, _) =
    board.act(world, id, "send_back", [
      #("note", json.string(note)),
      ..board.at(board.revision(world, id))
    ])
  card.submitted(world, id, card.start(world, id, note))
}

fn entry(hub: Hub, id: String) -> Int {
  database.current_wait(hub, id).since
}

fn sending(
  hub: Hub,
  person: Person,
  title: String,
  during: fn() -> Nil,
) -> List(String) {
  let send = fn(to, text) {
    case to == person.channel.id && card.news([text], title) != [] {
      True -> during()
      False -> Nil
    }
    record(hub)(to, text)
  }
  poller.pass(mattermost_support.with_mattermost(hub, [], [], send))
  card.news(mattermost_support.said(hub, person), title)
}

fn with_telegram(hub: Hub, owner: Person, run: fn(Hub, Person) -> Nil) -> Nil {
  let store = mattermost.postgres(hub.database, mattermost.on_telegram)
  use <- exception.defer(fn() {
    let _ = mattermost.unlink(store, owner.id)
    Nil
  })
  let telegram = Hub(..hub, store:)
  run(telegram, mattermost_support.linked_to(telegram, owner.id))
}

fn record(
  hub: Hub,
) -> fn(String, String) -> Result(Nil, mattermost.ApiFailure) {
  fn(to, text) {
    process.send(hub.sent, Sent(to, text))
    Ok(Nil)
  }
}

fn both(
  hub: Hub,
  telegram: Hub,
  send: fn(String, String) -> Result(Nil, mattermost.ApiFailure),
) -> Context {
  let context = mattermost_support.with_mattermost(hub, [], [], send)
  let assert [bot] = context.chats
  let other = telegram_bot(telegram, [], [], record(hub))
  Context(..context, chats: [other, bot])
}

fn telegram_bot(
  hub: Hub,
  channels: List(mattermost.Channel),
  posts: List(#(String, mattermost.Post)),
  send: fn(String, String) -> Result(Nil, mattermost.ApiFailure),
) -> Mattermost {
  let context = mattermost_support.with_mattermost(hub, channels, posts, send)
  let assert [Mattermost(store:, api:)] = context.chats
  Mattermost(
    store:,
    api: mattermost.Api(..api, surface: mattermost.on_telegram),
  )
}

fn write_to_telegram(telegram: Hub, person: Person) -> Nil {
  let post = mattermost_support.post(person, "start")
  let channel = mattermost_support.newer(person.channel)
  let bot =
    telegram_bot(telegram, [channel], [#(channel.id, post)], fn(_, _) {
      Ok(Nil)
    })
  inbox.read(telegram.context, bot, fn() { True })
  assert mattermost.is_handled(telegram.store, post.id) == Ok(True)
}

fn home_channel(context: Context, person: Person) -> String {
  let assert Ok(Some(home.Home(channel:, ..))) = home.of(context, person.id)
  channel
}
