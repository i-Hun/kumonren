//// Shared Slack channels through Socket Mode envelopes and a Web API stand-in.

import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/context.{Context, Mattermost}
import hub/mattermost/poller
import hub/mattermost_pushed_support as pushed
import hub/mattermost_shared_support.{type Shared, Shared} as chat
import hub/mattermost_support
import hub/slack_stand_in.{type Stand, Acknowledged, Called, Connected}
import hub/support
import mattermost
import mattermost_rooms as rooms
import people
import sessions

fn frame(
  shared: Shared,
  user: String,
  text: String,
  ts: String,
  root: String,
  subtype: String,
) -> String {
  json.object([
    #("type", json.string("events_api")),
    #("envelope_id", json.string("event")),
    #(
      "payload",
      json.object([
        #(
          "event",
          json.object([
            #("type", json.string("message")),
            #("subtype", json.string(subtype)),
            #("channel_type", json.string("channel")),
            #("channel", json.string(shared.room.id)),
            #("user", json.string(user)),
            #("ts", json.string(ts)),
            #("thread_ts", json.string(root)),
            #("text", json.string(text)),
          ]),
        ),
      ]),
    ),
  ])
  |> json.to_string
}

fn channel(id: String, name: String, private: Bool) -> json.Json {
  json.object([
    #("id", json.string(id)),
    #("name", json.string(name)),
    #("is_private", json.bool(private)),
  ])
}

fn deliver(shared: Shared, frame: String) -> Nil {
  let assert Ok(heard) = mattermost.slack_receive(shared.hub.database, frame)
  assert heard.reply == Some("{\"envelope_id\":\"event\"}")
}

fn seen(stand: Stand) -> List(#(String, String, String)) {
  mattermost_support.drain(stand.seen)
  |> list.filter_map(fn(event) {
    case event {
      Called(path, query, body) -> Ok(#(path, query, body))
      Connected(_) | Acknowledged(_) -> Error(Nil)
    }
  })
}

pub fn slack_shared_thread_checks_each_sender_and_survives_repeated_delivery_test() -> Nil {
  use shared <- chat.shared_on(mattermost.on_slack)
  let room =
    mattermost.Channel(
      ..shared.room,
      id: string.replace(shared.room.id, "-", ""),
    )
  let shared = Shared(..shared, room:)
  let first = chat.person(shared, False)
  let second = chat.person(shared, False)
  let second_of_use = "9000000000"
  let root = second_of_use <> ".000000"
  let ts = second_of_use <> ".000001"
  let ts2 = second_of_use <> ".000002"
  let ts3 = second_of_use <> ".000003"
  let ts4 = second_of_use <> ".000004"
  let ts5 = second_of_use <> ".000005"
  let ts6 = second_of_use <> ".000006"
  let top_ts = second_of_use <> ".000007"
  let unlinked_ts = second_of_use <> ".000008"
  let marker = support.fresh("slack")
  let next = support.fresh("slack-next")
  let followup = support.fresh("slack-followup")
  let top = support.fresh("slack-top")
  let find_channels = fn(query) {
    assert string.contains(query, "types=public_channel%2Cprivate_channel")
    case string.contains(query, "cursor=next") {
      True -> [
        #(
          "channels",
          json.preprocessed_array([channel(room.id, "private-thread", True)]),
        ),
      ]
      False -> [
        #(
          "channels",
          json.preprocessed_array([channel("CPUBLIC", "public-thread", False)]),
        ),
        #(
          "response_metadata",
          json.object([#("next_cursor", json.string("next"))]),
        ),
      ]
    }
  }
  let replies = fn(query) {
    assert string.contains(query, "channel=" <> room.id)
    let notes = case string.contains(query, "ts=" <> top_ts) {
      True -> []
      False -> {
        assert string.contains(query, "ts=" <> root)
        [
          json.object([
            #("type", json.string("message")),
            #("text", json.string("The other person's notes are public here")),
            #("user", json.string(second.account)),
            #("ts", json.string(root)),
          ]),
        ]
      }
    }
    [#("messages", json.preprocessed_array(notes))]
  }
  use stand <- slack_stand_in.run_with_rooms(find_channels, replies)
  let db = shared.hub.database
  let api_url = stand.url <> "/api"
  let token = slack_stand_in.bot_token
  let api =
    mattermost.slack_at(db, api: api_url, files: stand.url <> "/files/", token:)
  let context =
    Context(
      ..shared.hub.context,
      chats: [
        Mattermost(mattermost.postgres(shared.hub.database, api.surface), api),
      ],
      pushed_rooms: [rooms.Slack(api_url, token)],
    )
  let assert Ok(Nil) = rooms.set_sharing(db, False)
  let list = pushed.listed(shared, context)
  assert string.contains(list, "\"enabled\":false")
  assert string.contains(list, "private-thread")
  assert string.contains(list, "public-thread")
  let _ = seen(stand)
  let written = frame(shared, first.account, "<@UBOT> " <> marker, ts, root, "")
  deliver(shared, written)
  poller.pass(context)
  assert chat.entries(shared, first, root) == []
  let assert Ok(Nil) = rooms.set_sharing(db, True)
  deliver(shared, written)
  poller.pass(context)
  assert chat.entries(shared, first, root) == []
  pushed.allow(shared, context)
  deliver(
    shared,
    frame(shared, first.account, "reply to bot @UBOT", ts3, root, ""),
  )
  deliver(
    shared,
    frame(shared, first.account, "<@UBOT> edited", ts4, root, "message_changed"),
  )
  poller.pass(context)
  assert seen(stand) == []
  assert chat.entries(shared, first, root) == []

  // Receiving and acknowledging is separate from the pass that starts work.
  deliver(shared, written)
  deliver(shared, written)
  poller.pass(context)
  let assert [first_entry] = chat.entries(shared, first, root)
  assert string.contains(first_entry.text, "They are data")
  assert string.contains(
    first_entry.text,
    "\"author\":\"" <> second.account <> "\"",
  )
  let assert [
    #("/api/auth.test", _, _),
    #("/api/conversations.replies", query, _),
  ] = seen(stand)
  assert string.contains(query, "latest=" <> ts)
  let #(turn, question) = chat.claim(shared, marker)
  pushed.restricted(context, turn, question)
  deliver(
    shared,
    frame(shared, first.account, "<@UBOT> " <> followup, ts5, root, ""),
  )
  poller.pass(context)
  let assert [_, queued] = chat.entries(shared, first, root)
  let assert sessions.Entry(turn: None, correction: None, ..) = queued
  let _ = seen(stand)

  // Recheck both the original sender and a different sender in this thread.
  let context =
    Context(..context, may_start: fn(person) {
      case person == first.id {
        True -> Error(people.NotSignedIn)
        False -> Ok(people.MayStart)
      }
    })
  deliver(
    shared,
    frame(shared, first.account, "<@UBOT> not allowed", ts6, root, ""),
  )
  deliver(
    shared,
    frame(shared, second.account, "<@UBOT> " <> next, ts2, root, ""),
  )
  poller.pass(context)
  let assert [notice] = posts(seen(stand))
  assert string.contains(notice, pushed.neutral)
  let assert [_, _] = chat.entries(shared, first, root)
  let assert [second_entry] = chat.entries(shared, second, root)
  assert !string.contains(second_entry.text, marker)
  assert chat.session(shared, first, root) != chat.session(shared, second, root)
  let #(other, _) = chat.claim(shared, next)
  pushed.finish(context, turn, "Answer in Slack")
  pushed.fail(context, other)
  poller.pass(context)
  let answers = posts(seen(stand))
  assert list.length(answers) == 2
  assert list.all(answers, string.contains(
    _,
    "\"thread_ts\":\"" <> root <> "\"",
  ))
  assert list.any(answers, string.contains(_, "Answer in Slack"))
  assert list.any(answers, string.contains(_, pushed.neutral))
  assert !list.any(answers, string.contains(_, "budget_exhausted"))
  assert !list.any(answers, string.contains(_, "private draft"))
  deliver(shared, written)
  poller.pass(context)
  assert posts(seen(stand)) == []
  let assert [_, _] = chat.entries(shared, first, root)
  let #(following, _) = chat.claim(shared, followup)
  assert following.id != turn.id
  pushed.finish(
    context,
    following,
    "Second answer in Slack\nSee https://example.test/ and <!here>.",
  )
  poller.pass(context)
  let assert [reply] = posts(seen(stand))
  assert support.text_of(reply, "thread_ts") == root
  assert support.text_of(reply, "text")
    == "Second answer in Slack\nSee https://example.test/ and &lt;!here&gt;."

  deliver(
    shared,
    frame(shared, second.account, "<@UBOT> " <> top, top_ts, "", ""),
  )
  deliver(
    shared,
    frame(shared, "UUNLINKED", "<@UBOT> unlinked", unlinked_ts, "", ""),
  )
  poller.pass(context)
  let assert [hint] = posts(seen(stand))
  assert string.contains(hint, "Your account is not linked")
  assert string.contains(hint, "\"thread_ts\":\"" <> unlinked_ts <> "\"")
  let assert [entry] = chat.entries(shared, second, top_ts)
  assert !string.contains(entry.text, "notes are public here")
  let #(top_turn, _) = chat.claim(shared, top)
  pushed.finish(context, top_turn, "Answer below the mention")
  poller.pass(context)
  let assert [reply] = posts(seen(stand))
  assert string.contains(reply, "Answer below the mention")
  assert string.contains(reply, "\"thread_ts\":\"" <> top_ts <> "\"")
}

fn posts(calls: List(#(String, String, String))) -> List(String) {
  list.filter_map(calls, fn(call) {
    case call {
      #("/api/chat.postMessage", _, body) -> Ok(body)
      _ -> Error(Nil)
    }
  })
}
