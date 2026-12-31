import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import mattermost
import mattermost/database
import mattermost/database/sql
import mattermost/push
import mattermost_rooms as rooms
import pog

pub fn slack_queues_only_new_allowed_mentions_test() -> Nil {
  use _, db <- database.with_store
  let room = database.fresh()
  let closed = database.fresh()
  let id = database.fresh()
  let sender = database.fresh()
  assert rooms.set_sharing(db, False) == Ok(Nil)
  assert push.see_group(db, room, "Slack channel", False) == Ok(Nil)
  assert rooms.allow(db, room, None) == Ok(True)
  assert push.slack(
      db,
      room,
      "root",
      id,
      sender,
      "<@bot> off",
      9_000_000_000_000,
      [],
    )
    == Ok(Nil)
  let since = open_room(db, room)
  assert push.see_group(db, closed, "Not allowed", True) == Ok(Nil)
  assert push.slack(db, closed, "root", id, sender, "<@bot> closed", since, [])
    == Ok(Nil)
  assert push.slack(
      db,
      room,
      "root",
      id,
      sender,
      "<@bot> too old",
      since - 1,
      [],
    )
    == Ok(Nil)
  assert queued(db, room) == []
  assert queued(db, closed) == []
  let text = "<@bot> review <https://example.org|the report>"
  assert push.slack(db, room, "root", id, sender, text, since, []) == Ok(Nil)
  assert push.slack(db, room, "root", id, sender, "repeat", since, [])
    == Ok(Nil)
  let assert [saved] = queued(db, room)
  assert saved.id == id && saved.root == "root" && saved.sender == sender
  assert saved.text == text && !saved.telegram
  let store = mattermost.postgres(db, mattermost.on_slack)
  assert mattermost.handled(store, id, room, sender) == Ok(Nil)
  assert push.done(db, id) == Ok(Nil)
  assert push.slack(db, room, "root", id, sender, text, since, []) == Ok(Nil)
  assert queued(db, room) == []
}

pub fn telegram_context_in_an_ordinary_group_follows_only_ancestors_test() -> Nil {
  use _, db <- database.with_store
  let room = database.fresh()
  let other = database.fresh()
  let since = open_room(db, room)
  let other_since = open_room(db, other)
  let root = post("1", "", since, None)
  let embedded = post("2", "1", since + 1, None)
  let sibling = post("3", "2", since + 2, None)
  let mention = post("4", "2", since + 3, Some("review"))
  assert push.telegram(db, room, "", root, None, []) == Ok(Nil)
  assert push.telegram(
      db,
      other,
      "",
      post("2", "", other_since, None),
      None,
      [],
    )
    == Ok(Nil)
  assert push.telegram(db, room, "", sibling, Some(embedded), []) == Ok(Nil)
  assert push.telegram(db, room, "", mention, None, []) == Ok(Nil)
  let assert [pending] = queued(db, room)
  assert pending.root == "1" && pending.reply == "4" && pending.text == "review"
  assert pending.telegram
  let assert Ok(context) = push.context(db, pending)
  assert list.map(context, fn(post) { post.id }) == ["1", "2"]
}

pub fn telegram_topic_context_excludes_later_posts_in_the_same_second_test() -> Nil {
  use _, db <- database.with_store
  let room = database.fresh()
  let at = open_room(db, room)
  assert push.telegram(db, room, "20", post("3", "", at, None), None, [])
    == Ok(Nil)
  assert push.telegram(
      db,
      room,
      "20",
      post("2", "", at, Some("review")),
      None,
      [],
    )
    == Ok(Nil)
  assert push.telegram(db, room, "20", post("1", "", at, None), None, [])
    == Ok(Nil)
  let assert [pending] = queued(db, room)
  let assert Ok(context) = push.context(db, pending)
  assert list.map(context, fn(post) { post.id }) == ["1"]
}

pub fn telegram_topic_retention_leaves_older_mentions_pending_test() -> Nil {
  use _, db <- database.with_store
  let room = database.fresh()
  let since = open_room(db, room)
  let mention = post("1", "", since, Some("review"))
  assert push.telegram(db, room, "20", mention, None, []) == Ok(Nil)
  assert push.telegram(db, room, "21", post("2", "", since + 2, None), None, [])
    == Ok(Nil)
  let ids = int.range(102, 2, [], list.prepend)
  list.each(ids, fn(id) {
    assert push.telegram(
        db,
        room,
        "20",
        post(int.to_string(id), "", since + id, None),
        None,
        [],
      )
      == Ok(Nil)
  })
  let latest = post("103", "", since + 103, Some("review again"))
  assert push.telegram(db, room, "20", latest, None, []) == Ok(Nil)
  let assert [old, pending] = queued(db, room)
  assert old.reply == "1" && pending.reply == "103"
  assert pending.root == "20" && pending.topic == "20"
  let assert Ok(context) = push.context(db, pending)
  assert list.map(context, fn(post) { post.id })
    == list.map(list.drop(ids, 1), int.to_string)
}

pub fn closing_sharing_and_disallowing_purge_requests_and_context_test() -> Nil {
  use _, db <- database.with_store
  let room = database.fresh()
  let other = database.fresh()
  let since = open_room(db, room)
  let other_since = open_room(db, other)
  // Keep the old posts eligible by timestamp when the room is reopened; they
  // must nevertheless be gone rather than hidden by the newer start time.
  let future = int.max(since, other_since) + 60_000
  let seed = post("1", "", future, Some("review"))
  assert push.telegram(db, room, "20", seed, None, []) == Ok(Nil)
  assert push.telegram(db, other, "20", seed, None, []) == Ok(Nil)
  assert rooms.disallow(db, room) == Ok(True)
  assert push.is_open(db, room) == Ok(None)
  assert rooms.allow(db, room, None) == Ok(True)
  assert queued(db, room) == []
  let again = post("2", "", future + 1, Some("review again"))
  assert push.telegram(db, room, "20", again, None, []) == Ok(Nil)
  let assert [new] = queued(db, room)
  assert push.context(db, new) == Ok([])
  let assert [_] = queued(db, other)
  assert rooms.set_sharing(db, False) == Ok(Nil)
  assert rooms.set_sharing(db, True) == Ok(Nil)
  assert queued(db, other) == []
  assert push.telegram(db, other, "20", again, None, []) == Ok(Nil)
  let assert [new] = queued(db, other)
  assert push.context(db, new) == Ok([])
}

pub fn a_concurrent_ingress_cannot_survive_disallowing_the_room_test() -> Nil {
  use _, db <- database.with_store
  let room = database.fresh()
  let since = open_room(db, room)
  let written = since + 60_000
  let assert [Ok(Nil), Ok(Nil)] =
    database.at_once([
      fn() {
        push.telegram(
          db,
          room,
          "20",
          post("1", "", written, Some("review")),
          None,
          [],
        )
      },
      fn() {
        let assert Ok(True) = rooms.disallow(db, room)
        Ok(Nil)
      },
    ])
  assert rooms.allow(db, room, None) == Ok(True)
  assert queued(db, room) == []
  assert push.telegram(
      db,
      room,
      "20",
      post("2", "", written + 1, Some("again")),
      None,
      [],
    )
    == Ok(Nil)
  let assert [new] = queued(db, room)
  assert push.context(db, new) == Ok([])
}

pub fn waiting_mentions_expire_after_one_day_test() -> Nil {
  use _, db <- database.with_store
  let room = database.fresh()
  let since = open_room(db, room)
  let old = database.fresh()
  let new = database.fresh()
  assert push.slack(db, room, "root", old, "sender", "<@bot> fail", since, [])
    == Ok(Nil)
  assert push.slack(db, room, "root", new, "sender", "<@bot> retry", since, [])
    == Ok(Nil)
  let assert Ok(_) = sql.age_mention(db, old)
  let assert Ok(_) = push.prune(db)
  let assert Ok(pog.Returned(rows: [expired], ..)) = sql.stored_mention(db, old)
  let assert Ok(pog.Returned(rows: [kept], ..)) = sql.stored_mention(db, new)
  assert !expired.stored && kept.stored
}

fn open_room(db: pog.Connection, room: String) -> Int {
  let assert Ok(Nil) = push.see_group(db, room, "A group", True)
  let assert Ok(True) = rooms.allow(db, room, None)
  let assert Ok(Nil) = rooms.set_sharing(db, True)
  let assert Ok(Some(open)) = rooms.open(db, room)
  open.since_ms
}

fn post(
  id: String,
  parent: String,
  at: Int,
  request: Option(String),
) -> push.TelegramPost {
  push.TelegramPost(id, parent, "sender", "Sender", "post " <> id, at, request)
}

fn queued(db: pog.Connection, room: String) -> List(push.Pending) {
  let assert Ok(all) = push.pending(db)
  list.filter(all, fn(pending) { pending.room == room })
}
