//// Slack's thread history and channel discovery against its Web API stand-in.

import gleam/http.{Get, Put}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import gleam/uri
import hub/context.{type Context, Context, Mattermost}
import hub/mattermost/poller
import hub/mattermost_shared_support.{type Shared, Shared}
import hub/shared_chats_api
import hub/slack_stand_in.{type Stand}
import mattermost
import mattermost_rooms as rooms
import people.{Person}
import wisp.{type Response}
import wisp/simulate

fn ts(number: Int) -> String {
  "9000000000." <> string.pad_start(int.to_string(number), 6, "0")
}

fn id(room: String, number: Int) -> String {
  room <> "-" <> string.replace(ts(number), ".", "_")
}

fn between(first: Int, last: Int) -> List(Int) {
  int.range(last, first - 1, [], list.prepend)
}

fn replies(first: Int, last: Int, after: String) -> #(Int, String) {
  let body =
    json.object([
      #("ok", json.bool(True)),
      #(
        "messages",
        json.array(between(first, last), fn(number) {
          json.object([
            #("ts", json.string(ts(number))),
            #("user", json.string("U1")),
            #("text", json.string("Reply " <> int.to_string(number))),
          ])
        }),
      ),
      #(
        "response_metadata",
        json.object([#("next_cursor", json.string(after))]),
      ),
    ])
  #(200, json.to_string(body))
}

fn mention(room: String, sender: String) -> String {
  json.object([
    #("type", json.string("events_api")),
    #("envelope_id", json.string("mention")),
    #(
      "payload",
      json.object([
        #(
          "event",
          json.object([
            #("type", json.string("message")),
            #("channel_type", json.string("channel")),
            #("channel", json.string(room)),
            #("user", json.string(sender)),
            #("text", json.string("<@UBOT> What about this?")),
            #("ts", json.string(ts(123))),
            #("thread_ts", json.string(ts(0))),
          ]),
        ),
      ]),
    ),
  ])
  |> json.to_string
}

pub fn slack_thread_keeps_its_root_and_the_latest_replies_through_the_mention_test() -> Nil {
  use shared <- mattermost_shared_support.shared_on(mattermost.on_slack)
  let db = shared.hub.database
  let room = string.replace(shared.room.id, "-", "")
  let shared =
    Shared(..shared, room: mattermost.Channel(..shared.room, id: room))
  let person = mattermost_shared_support.person(shared, False)
  let assert Ok(Nil) =
    rooms.see(db, mattermost.on_slack, [rooms.Listed(room, room, False)])
  let assert Ok(True) = rooms.allow(db, room, Some(shared.team))
  let reply = fn(query) {
    let assert Ok(query) = uri.parse_query(query)
    assert list.key_find(query, "channel") == Ok(room)
    assert list.key_find(query, "ts") == Ok(ts(0))
    assert list.key_find(query, "latest") == Ok(ts(123))
    assert list.key_find(query, "inclusive") == Ok("true")
    case list.key_find(query, "cursor") {
      Error(Nil) -> replies(0, 24, "page-2")
      Ok("page-2") -> replies(25, 49, "page-3")
      Ok("page-3") -> replies(50, 74, "page-4")
      Ok("page-4") -> replies(75, 99, "page-5")
      // A post in the same millisecond but after the mention is not context.
      Ok("page-5") -> replies(100, 124, "after-mention")
      Ok(_) -> #(503, "")
    }
  }
  use stand <- slack_stand_in.run_with_room_calls(fn(_) { #(503, "") }, reply)
  let assert Ok(heard) =
    mattermost.slack_receive(db, mention(room, person.account))
  assert heard.reply == Some("{\"envelope_id\":\"mention\"}")
  let assert Ok(pending) = rooms.pending(db)
  let assert Ok(asked) =
    list.find(pending, fn(post) { post.id == id(room, 123) })
  let assert Ok(posts) =
    rooms.slack_thread(stand.url <> "/api", slack_stand_in.bot_token, asked)
  // One extra reply lets the caller show that it omitted older context.
  let tail = list.map(between(24, 123), fn(number) { id(room, number) })
  assert list.map(posts, fn(post) { post.id }) == [id(room, 0), ..tail]
  let api = stand.url <> "/api"
  let token = slack_stand_in.bot_token
  let bot = mattermost.slack_at(db, api:, token:, files: stand.url)
  let context =
    Context(
      ..shared.hub.context,
      chats: [
        Mattermost(mattermost.postgres(shared.hub.database, bot.surface), bot),
      ],
      pushed_rooms: [rooms.Slack(api, token)],
    )
  poller.pass(context)
  let assert [entry] = mattermost_shared_support.entries(shared, person, ts(0))
  let assert [_, history] =
    string.split(
      entry.text,
      "Older or longer messages of the thread were left out.\n",
    )
  let lines = string.split(history, "\n")
  let assert [root, first, ..] = lines
  assert string.ends_with(root, "\"Reply 0\"}")
  assert string.ends_with(first, "\"Reply 25\"}")
  let assert Ok(last) = list.last(lines)
  assert string.ends_with(last, "\"Reply 122\"}")
  let assert Ok(True) = rooms.disallow(db, room)
  Nil
}

fn admin_context(shared: Shared, stand: Stand) -> Context {
  Context(..shared.hub.context, pushed_rooms: [
    rooms.Slack(stand.url <> "/api", slack_stand_in.bot_token),
  ])
}

fn show(shared: Shared, stand: Stand) -> Response {
  shared_chats_api.show(
    simulate.request(Get, "/"),
    admin_context(shared, stand),
    Person(..people.local_user, id: shared.admin),
    [],
  )
}

pub fn slack_without_channel_scopes_leaves_the_admin_listing_usable_test() -> Nil {
  use shared <- mattermost_shared_support.shared_on(mattermost.on_slack)
  use stand <- slack_stand_in.run_with_room_calls(
    fn(_) { #(200, "{\"ok\":false,\"error\":\"missing_scope\"}") },
    fn(_) { #(503, "") },
  )
  let listed = show(shared, stand)
  assert listed.status == 200
  assert string.contains(simulate.read_body(listed), "\"channels\":[]")
  let assert Ok(Some(open)) = rooms.open(shared.hub.database, shared.room.id)
  assert open.team == Some(shared.team)
  let switch =
    shared_chats_api.switch(
      simulate.request(Put, "/")
        |> simulate.json_body(json.object([#("enabled", json.bool(False))])),
      admin_context(shared, stand),
      Person(..people.local_user, id: shared.admin),
      [],
    )
  assert switch.status == 204
  assert string.contains(
    simulate.read_body(show(shared, stand)),
    "\"enabled\":false",
  )
}

pub fn failed_slack_channel_discovery_surfaces_as_unavailable_test() -> Nil {
  use shared <- mattermost_shared_support.shared_on(mattermost.on_slack)
  use stand <- slack_stand_in.run_with_room_calls(fn(_) { #(503, "") }, fn(_) {
    #(503, "")
  })
  assert show(shared, stand).status == 503
}
