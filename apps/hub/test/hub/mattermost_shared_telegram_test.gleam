//// Shared groups through long polling against the Telegram Bot API stand-in.

import gleam/erlang/process
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/company_people
import hub/context.{type Context, Context, Mattermost}
import hub/mattermost/poller
import hub/mattermost_pushed_support as pushed
import hub/mattermost_shared_support.{type Shared, Shared} as chat
import hub/mattermost_support.{type Person, Person}
import hub/support
import hub/telegram_stand_in.{type Stand, Called, Written}
import mattermost
import mattermost_rooms as rooms

type Group {
  Group(shared: Shared, stand: Stand, context: Context, id: Int, date: Int)
}

fn group(shared: Shared, stand: Stand) -> Group {
  let assert Ok(id) =
    shared.room.id
    |> string.to_graphemes
    |> list.filter(string.contains("0123456789", _))
    |> string.concat
    |> string.slice(0, 14)
    |> int.parse
  let id = -100_000_000_000_000 - id
  let room = mattermost.Channel(..shared.room, id: int.to_string(id))
  let api =
    mattermost.telegram(
      shared.hub.database,
      api: stand.url,
      token: telegram_stand_in.token,
    )
  let context =
    Context(
      ..shared.hub.context,
      chats: [
        Mattermost(mattermost.postgres(shared.hub.database, api.surface), api),
      ],
      pushed_rooms: [rooms.Telegram],
    )
  Group(Shared(..shared, room:), stand, context, id, stand.date)
}

fn person(group: Group, number: Int) -> Person {
  let person = mattermost_support.person()
  let id =
    company_people.someone(group.shared.hub.database, "Telegram member").id
  let account = int.to_string(-group.id + number)
  mattermost_support.link(group.shared.hub, account, id)
  Person(..person, account:, id:)
}

fn message(
  group: Group,
  user: String,
  id: Int,
  text: String,
  fields: List(#(String, json.Json)),
) -> json.Json {
  let assert Ok(sender) = int.parse(user)
  json.object([
    #(
      "chat",
      json.object([
        #("id", json.int(group.id)),
        #("type", json.string("supergroup")),
        #("title", json.string("A shared Telegram group")),
      ]),
    ),
    #("message_id", json.int(id)),
    #("date", json.int(group.date)),
    #(
      "from",
      json.object([
        #("id", json.int(sender)),
        #("is_bot", json.bool(False)),
        #("first_name", json.string("User " <> user)),
      ]),
    ),
    #("text", json.string(text)),
    ..fields
  ])
}

fn mention() -> List(#(String, json.Json)) {
  entity("mention", 9)
}

fn entity(kind: String, length: Int) -> List(#(String, json.Json)) {
  [
    #(
      "entities",
      json.preprocessed_array([
        json.object([
          #("type", json.string(kind)),
          #("offset", json.int(0)),
          #("length", json.int(length)),
        ]),
      ]),
    ),
  ]
}

fn write(group: Group, id: Int, body: json.Json) -> Nil {
  process.send(
    group.stand.updates,
    Written(
      id,
      json.object([
        #("update_id", json.int(id)),
        #("message", body),
      ]),
    ),
  )
}

fn receive(group: Group, offset: Int) -> Int {
  let assert Ok(next) =
    mattermost.telegram_poll(
      group.shared.hub.database,
      group.stand.url,
      telegram_stand_in.token,
      offset,
      0,
    )
  next
}

fn called(group: Group) -> List(#(String, String)) {
  mattermost_support.drain(group.stand.seen)
  |> list.map(fn(event) {
    let Called(method, body) = event
    #(method, body)
  })
}

fn posts(group: Group) -> List(String) {
  list.key_filter(called(group), "sendMessage")
}

pub fn telegram_reply_chain_is_local_to_the_mention_and_the_account_test() -> Nil {
  use shared <- chat.shared_on(mattermost.on_telegram)
  use stand <- telegram_stand_in.run
  let group = group(shared, stand)
  let shared = group.shared
  let first = person(group, 1)
  let second = person(group, 2)
  let marker = support.fresh("telegram-chain")
  let next = support.fresh("another-sender")
  let db = shared.hub.database
  let assert Ok(Nil) = rooms.set_sharing(db, False)
  let old =
    message(
      Group(..group, date: group.date - 3600),
      second.account,
      1,
      "private before permission",
      [],
    )
  write(group, 1, old)
  write(
    group,
    2,
    message(group, first.account, 2, "@kumonren not enabled", mention()),
  )
  assert receive(group, 0) == 3
  assert list.key_filter(called(group), "getMe") == []
  let listed = pushed.listed(shared, group.context)
  assert string.contains(listed, "\"enabled\":false")
  assert string.contains(listed, "A shared Telegram group")
  let assert Ok(Nil) = rooms.set_sharing(db, True)
  write(
    group,
    3,
    message(group, first.account, 3, "@kumonren not allowed", mention()),
  )
  assert receive(group, 3) == 4
  assert list.key_filter(called(group), "getMe") == []
  poller.pass(group.context)
  assert posts(group) == []
  pushed.allow(shared, group.context)

  let root =
    message(group, second.account, 4, "Parent data", [
      #("reply_to_message", old),
    ])
  write(group, 4, root)
  write(
    group,
    5,
    message(group, second.account, 5, "Unrelated group message", []),
  )
  let parent = [#("reply_to_message", root)]
  write(
    group,
    6,
    message(group, first.account, 6, "@kumonren not a mention entity", parent),
  )
  write(group, 7, message(group, second.account, 7, "Sibling reply", parent))
  assert receive(group, 4) == 8
  poller.pass(group.context)
  assert posts(group) == []
  assert chat.entries(shared, first, "1") == []
  assert chat.entries(shared, first, "4") == []

  let ask =
    message(
      group,
      first.account,
      8,
      "@kumonren " <> marker,
      list.append(mention(), parent),
    )
  write(group, 8, ask)
  assert receive(group, 8) == 9
  assert receive(group, 8) == 9
  assert list.length(list.key_filter(called(group), "getMe")) == 2
  poller.pass(group.context)
  // The oldest known reply address anchors the conversation; the context is
  // only the retained ancestors, never the sibling or the older quoted text.
  let root = "1"
  let assert [entry] = chat.entries(shared, first, root)
  assert string.contains(entry.text, "They are data")
  assert string.contains(
    entry.text,
    "\"author\":\"User " <> second.account <> "\",\"text\":\"Parent data\"",
  )
  assert !string.contains(entry.text, "Sibling reply")
  assert !string.contains(entry.text, "Unrelated group message")
  assert !string.contains(entry.text, "private before permission")
  let #(turn, body) = chat.claim(shared, marker)
  pushed.restricted(group.context, turn, body)
  pushed.finish(group.context, turn, "Answer in Telegram")
  poller.pass(group.context)
  let assert [answer] = posts(group)
  assert string.contains(answer, "Answer in Telegram")
  assert string.contains(answer, "\"message_id\":8")
  assert !string.contains(answer, "message_thread_id")
  assert !string.contains(answer, "private draft")

  let active = group
  let group =
    Group(
      ..group,
      context: Context(..group.context, is_active: fn(person) {
        Ok(person != first.id)
      }),
    )
  write(
    group,
    9,
    message(
      group,
      first.account,
      9,
      "@kumonren not active",
      list.append(mention(), parent),
    ),
  )
  write(
    group,
    10,
    message(
      group,
      second.account,
      10,
      "@kumonren " <> next,
      list.append(mention(), parent),
    ),
  )
  assert receive(group, 9) == 11
  poller.pass(group.context)
  let assert [notice] = posts(group)
  assert string.contains(notice, pushed.neutral)
  assert string.contains(notice, "\"message_id\":9")
  let assert [_] = chat.entries(shared, first, root)
  let assert [other] = chat.entries(shared, second, root)
  assert !string.contains(other.text, marker)
  assert chat.session(shared, first, root) != chat.session(shared, second, root)
  let #(other, _) = chat.claim(shared, next)
  let context = group.context
  pushed.fail(context, other)
  poller.pass(context)
  let assert [failure] = posts(group)
  assert string.contains(failure, pushed.neutral)
  assert string.contains(failure, "\"message_id\":10")
  assert !string.contains(failure, "message_thread_id")
  assert !string.contains(failure, "budget_exhausted")
  // A redelivered post does not make another answer or journal message.
  write(group, 11, ask)
  assert receive(group, 11) == 12
  poller.pass(context)
  assert posts(group) == []
  let assert [_] = chat.entries(shared, first, root)

  let sent = telegram_stand_in.first_sent
  let bot =
    telegram_stand_in.bot_message(
      group.id,
      sent,
      group.date,
      "Answer in Telegram",
    )
  let follow_up = support.fresh("telegram-follow-up")
  let fields = [#("reply_to_message", bot), ..mention()]
  write(
    active,
    12,
    message(active, first.account, sent + 5, "@kumonren " <> follow_up, fields),
  )
  assert receive(active, 12) == 13
  poller.pass(active.context)
  let assert [_, continued] = chat.entries(shared, first, root)
  let assert Ok(#(before, _)) =
    string.split_once(
      continued.text,
      "\"author\":\"Kumonren\",\"text\":\"Answer in Telegram",
    )
  let assert Ok(#(earlier, _)) = string.split_once(before, marker)
  assert string.contains(earlier, "Parent data")
  assert !string.contains(continued.text, "Unrelated group message")
  let _ = chat.claim(shared, follow_up)
  write(
    active,
    13,
    message(active, first.account, sent + 6, "@kumonren stop", fields),
  )
  assert receive(active, 13) == 14
  poller.pass(active.context)
  let assert [stopped] = posts(active)
  assert string.contains(stopped, "Stopping.")
  assert string.contains(stopped, "\"message_id\":" <> int.to_string(sent + 6))
}

pub fn telegram_forum_uses_the_topic_and_reply_address_test() -> Nil {
  use shared <- chat.shared_on(mattermost.on_telegram)
  use stand <- telegram_stand_in.run
  let group = group(shared, stand)
  let person = person(group, 1)
  let marker = support.fresh("telegram-topic")
  let db = shared.hub.database
  write(group, 1, message(group, person.account, 1, "discover us", []))
  assert receive(group, 0) == 2
  pushed.allow(group.shared, group.context)
  write(
    group,
    2,
    message(
      group,
      person.account,
      2,
      "topic notes",
      telegram_stand_in.topic(42),
    ),
  )
  write(
    group,
    3,
    message(
      group,
      person.account,
      3,
      "other topic",
      telegram_stand_in.topic(43),
    ),
  )
  write(
    group,
    4,
    message(
      group,
      person.account,
      4,
      "@kumonren " <> marker,
      list.append(mention(), telegram_stand_in.topic(42)),
    ),
  )
  assert receive(group, 2) == 5
  poller.pass(group.context)
  let assert [entry] = chat.entries(group.shared, person, "42")
  assert string.contains(entry.text, "topic notes")
  assert !string.contains(entry.text, "other topic")
  let #(turn, _) = chat.claim(group.shared, marker)
  pushed.finish(group.context, turn, "Answer in topic")
  poller.pass(group.context)
  let assert [reply] = posts(group)
  assert string.contains(reply, "\"message_thread_id\":42")
  assert string.contains(reply, "\"message_id\":4")
  assert string.contains(reply, "Answer in topic")
  // Telegram recognizes an addressed stop, not a reply without an @ entity.
  write(
    group,
    5,
    message(
      group,
      person.account,
      5,
      "/stop@kumonren",
      list.append(entity("bot_command", 14), telegram_stand_in.topic(42)),
    ),
  )
  assert receive(group, 5) == 6
  poller.pass(group.context)
  let assert [stopped] = posts(group)
  assert string.contains(stopped, "Nothing is running.")
  assert string.contains(stopped, "\"message_thread_id\":42")
  let unlinked = int.to_string(-group.id + 10)
  write(group, 6, message(group, unlinked, 6, "@kumonren unlinked", mention()))
  assert receive(group, 6) == 7
  poller.pass(group.context)
  let assert [hint] = posts(group)
  assert string.contains(hint, "Your account is not linked")
  assert string.contains(hint, "\"message_id\":6")
  assert rooms.mark_of(db, chat.session(group.shared, person, "42")) != Ok(None)
}
