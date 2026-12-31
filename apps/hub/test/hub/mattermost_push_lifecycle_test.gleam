import gleam/erlang/process
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/context.{type Context, Context, Mattermost}
import hub/mattermost/poller
import hub/mattermost_pushed_support as pushed
import hub/mattermost_shared_support.{type Shared, Shared} as chat
import hub/mattermost_support
import hub/slack_stand_in
import hub/telegram_stand_in
import mattermost
import mattermost_rooms as rooms

pub fn a_running_slack_poller_forgets_channels_the_bot_left_test() -> Nil {
  use shared <- chat.shared_on(mattermost.on_slack)
  use stand <- slack_stand_in.run
  let shared = allow(shared, slack_id(shared))
  let context = slack(shared, stand)
  let assert Ok(Some(_)) = rooms.open(context.database, shared.room.id)
  let assert [bot] = context.chats
  let assert Ok(worker) = poller.start(context, bot, 2000)
  let gone = wait_until_absent(shared, 120)
  let released = wait_for_pass(shared.hub.store, 60)
  process.unlink(worker.pid)
  process.kill(worker.pid)
  assert gone && released
  assert rooms.allow(context.database, shared.room.id, None) == Ok(False)
}

pub fn slack_forgets_a_mention_only_when_its_thread_is_permanently_gone_test() -> Nil {
  use shared <- chat.shared_on(mattermost.on_slack)
  let time = int.to_string(pushed.future())
  let missing = time <> ".000001"
  let retry = time <> ".000002"
  use stand <- slack_stand_in.run_with_room_calls(
    fn(_) { #(200, "{\"ok\":true,\"channels\":[]}") },
    fn(query) {
      case string.contains(query, "ts=" <> missing) {
        True -> #(200, "{\"ok\":false,\"error\":\"thread_not_found\"}")
        False -> #(503, "")
      }
    },
  )
  let shared = allow(shared, slack_id(shared))
  let person = chat.person(shared, False)
  list.each([missing, retry], fn(ts) {
    slack_frame(shared, [
      #("ts", json.string(ts)),
      #("user", json.string(person.account)),
      #("text", json.string("<@UBOT> waiting")),
    ])
  })
  let assert Ok(temporary) =
    list.find(pending(shared), fn(post) { string.ends_with(post.id, "000002") })
  poller.pass(slack(shared, stand))
  assert pending(shared) == [temporary]
  slack_frame(shared, [
    #("ts", json.string(missing)),
    #("user", json.string(person.account)),
    #("text", json.string("<@UBOT> redelivered")),
  ])
  assert pending(shared) == [temporary]
}

pub fn slack_changes_replace_or_drop_only_waiting_mentions_test() -> Nil {
  use shared <- chat.shared_on(mattermost.on_slack)
  let shared = allow(shared, slack_id(shared))
  let ts = int.to_string(pushed.future()) <> ".000001"
  slack_frame(shared, [
    #("ts", json.string(ts)),
    #("user", json.string("U1")),
    #("text", json.string("<@UBOT> old")),
  ])
  slack_frame(shared, [
    #("subtype", json.string("message_changed")),
    #(
      "message",
      json.object([
        #("ts", json.string(ts)),
        #("text", json.string("<@UBOT> revised")),
      ]),
    ),
  ])
  let assert [one] = pending(shared)
  assert one.text == "<@UBOT> revised"
  slack_frame(shared, [
    #("subtype", json.string("message_deleted")),
    #("deleted_ts", json.string(ts)),
  ])
  assert pending(shared) == []
  slack_frame(shared, [
    #("subtype", json.string("message_changed")),
    #(
      "message",
      json.object([
        #("ts", json.string(ts)),
        #("text", json.string("<@UBOT> not a new turn")),
      ]),
    ),
  ])
  assert pending(shared) == []
}

pub fn telegram_departure_purges_the_permission_mentions_and_context_test() -> Nil {
  use shared <- chat.shared_on(mattermost.on_telegram)
  use stand <- telegram_stand_in.run
  let id = telegram_id(shared)
  membership(stand, id, 1, "member")
  assert telegram_poll(shared, stand, 0) == 2
  let shared = allow(shared, int.to_string(id))
  telegram_write(stand, id, 2, "message", "@kumonren original", [])
  assert telegram_poll(shared, stand, 2) == 3
  let assert [old] = pending(shared)
  membership(stand, id, 3, "kicked")
  assert telegram_poll(shared, stand, 3) == 4
  assert rooms.allow(shared.hub.database, shared.room.id, None) == Ok(False)
  membership(stand, id, 4, "member")
  assert telegram_poll(shared, stand, 4) == 5
  assert rooms.open(shared.hub.database, shared.room.id) == Ok(None)
  assert rooms.allow(shared.hub.database, shared.room.id, None) == Ok(True)
  assert pending(shared) == []
  telegram_write(stand, id, 5, "message", "@kumonren again", [])
  assert telegram_poll(shared, stand, 5) == 6
  let assert [new] = pending(shared)
  assert new.id != old.id
  assert rooms.telegram_thread(shared.hub.database, new) == Ok([])
  membership(stand, id, 6, "left")
  assert telegram_poll(shared, stand, 6) == 7
  assert rooms.allow(shared.hub.database, shared.room.id, None) == Ok(False)
}

pub fn telegram_edit_updates_history_and_the_waiting_mention_without_opening_another_test() -> Nil {
  use shared <- chat.shared_on(mattermost.on_telegram)
  use stand <- telegram_stand_in.run
  let id = telegram_id(shared)
  membership(stand, id, 1, "member")
  assert telegram_poll(shared, stand, 0) == 2
  let shared = allow(shared, int.to_string(id))
  telegram_write(stand, id, 2, "message", "@kumonren original", [])
  assert telegram_poll(shared, stand, 2) == 3
  telegram_write(stand, id, 3, "edited_message", "@kumonren revised", [
    #("message_id", json.int(2)),
  ])
  telegram_write(stand, id, 4, "edited_message", "@kumonren never seen", [])
  telegram_write(stand, id, 5, "message", "@kumonren next", [])
  assert telegram_poll(shared, stand, 3) == 6
  let assert [edited, following] = pending(shared)
  assert edited.text == "revised"
  let assert Ok([earlier]) =
    rooms.telegram_thread(shared.hub.database, following)
  assert earlier.message == "@kumonren revised"
  telegram_write(stand, id, 6, "edited_message", "no longer mentioned", [
    #("message_id", json.int(2)),
    #("entities", json.preprocessed_array([])),
  ])
  assert telegram_poll(shared, stand, 6) == 7
  assert pending(shared) == [following]
}

fn allow(shared: Shared, id: String) -> Shared {
  let database = shared.hub.database
  let assert Ok(current) = rooms.list(database)
  let current = list.filter(current, fn(room) { room.surface == "slack" })
  // Telegram has told of its group already.
  case
    list.any(current, fn(room) { room.id == id }) || string.starts_with(id, "-")
  {
    True -> Nil
    False -> {
      assert rooms.see(database, mattermost.on_slack, [
          rooms.Listed(id, "Shared", False),
          ..list.map(current, fn(room) {
            rooms.Listed(room.id, room.name, room.private)
          })
        ])
        == Ok(Nil)
      Nil
    }
  }
  assert rooms.set_sharing(database, True) == Ok(Nil)
  assert rooms.allow(database, id, None) == Ok(True)
  Shared(..shared, room: mattermost.Channel(..shared.room, id:))
}

fn pending(shared: Shared) -> List(rooms.Pending) {
  let assert Ok(posts) = rooms.pending(shared.hub.database)
  list.filter(posts, fn(post) { post.room == shared.room.id })
}

fn slack_id(shared: Shared) -> String {
  "C" <> string.replace(shared.room.id, "-", "")
}

fn slack(shared: Shared, stand: slack_stand_in.Stand) -> Context {
  let api = stand.url <> "/api"
  let token = slack_stand_in.bot_token
  let bot =
    mattermost.slack_at(shared.hub.database, api:, files: stand.url, token:)
  Context(
    ..shared.hub.context,
    chats: [
      Mattermost(mattermost.postgres(shared.hub.database, bot.surface), bot),
    ],
    pushed_rooms: [rooms.Slack(api, token)],
  )
}

fn slack_frame(shared: Shared, fields: List(#(String, json.Json))) -> Nil {
  let event =
    json.object([
      #("type", json.string("message")),
      #("channel_type", json.string("channel")),
      #("channel", json.string(shared.room.id)),
      ..fields
    ])
  let body =
    json.object([
      #("type", json.string("events_api")),
      #("envelope_id", json.string("ticket")),
      #("payload", json.object([#("event", event)])),
    ])
  let assert Ok(heard) =
    mattermost.slack_receive(shared.hub.database, json.to_string(body))
  assert heard.reply == Some("{\"envelope_id\":\"ticket\"}")
  Nil
}

fn wait_until_absent(shared: Shared, tries: Int) -> Bool {
  case rooms.open(shared.hub.database, shared.room.id), tries {
    Ok(None), _ -> True
    _, 0 -> False
    _, _ -> {
      process.sleep(30)
      wait_until_absent(shared, tries - 1)
    }
  }
}

fn wait_for_pass(store: mattermost.Store, tries: Int) -> Bool {
  let passed = process.new_subject()
  let assert Ok(Nil) =
    mattermost.alone(store, "check-membership", 5000, fn(_) {
      process.send(passed, Nil)
    })
  case process.receive(passed, 0), tries {
    Ok(Nil), _ -> True
    Error(Nil), 0 -> False
    Error(Nil), _ -> {
      process.sleep(30)
      wait_for_pass(store, tries - 1)
    }
  }
}

fn telegram_id(shared: Shared) -> Int {
  let digits =
    shared.room.id
    |> string.to_graphemes
    |> list.filter(string.contains("0123456789", _))
    |> list.take(12)
    |> string.concat
  let assert Ok(id) = int.parse("100" <> digits)
  0 - id
}

fn telegram_chat(id: Int) -> json.Json {
  json.object([
    #("id", json.int(id)),
    #("type", json.string("supergroup")),
    #("title", json.string("Group")),
  ])
}

fn membership(
  stand: telegram_stand_in.Stand,
  id: Int,
  update: Int,
  status: String,
) -> Nil {
  write(
    stand,
    update,
    "my_chat_member",
    json.object([
      #("chat", telegram_chat(id)),
      #("new_chat_member", json.object([#("status", json.string(status))])),
    ]),
  )
}

fn telegram_write(
  stand: telegram_stand_in.Stand,
  id: Int,
  update: Int,
  kind: String,
  text: String,
  overrides: List(#(String, json.Json)),
) -> Nil {
  let entity =
    json.object([
      #("type", json.string("mention")),
      #("offset", json.int(0)),
      #("length", json.int(9)),
    ])
  let fields = [
    #("message_id", json.int(update)),
    #("date", json.int(pushed.future())),
    #("chat", telegram_chat(id)),
    #(
      "from",
      json.object([
        #("id", json.int(5)),
        #("is_bot", json.bool(False)),
        #("first_name", json.string("Ada")),
      ]),
    ),
    #("text", json.string(text)),
    #("is_topic_message", json.bool(True)),
    #("message_thread_id", json.int(1)),
    #("entities", json.preprocessed_array([entity])),
  ]
  write(
    stand,
    update,
    kind,
    json.object(
      list.fold(overrides, fields, fn(fields, field) {
        list.key_set(fields, field.0, field.1)
      }),
    ),
  )
}

fn write(
  stand: telegram_stand_in.Stand,
  update: Int,
  kind: String,
  body: json.Json,
) -> Nil {
  process.send(
    stand.updates,
    telegram_stand_in.Written(
      update,
      json.object([#("update_id", json.int(update)), #(kind, body)]),
    ),
  )
}

fn telegram_poll(
  shared: Shared,
  stand: telegram_stand_in.Stand,
  offset: Int,
) -> Int {
  let assert Ok(next) =
    mattermost.telegram_poll(
      shared.hub.database,
      stand.url,
      telegram_stand_in.token,
      offset,
      0,
    )
  let _ = mattermost_support.drain(stand.seen)
  next
}
