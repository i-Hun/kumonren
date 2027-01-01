import gleam/list
import gleam/option.{None, Some}
import mattermost
import mattermost/database
import mattermost/push
import mattermost_cards
import mattermost_destinations as destinations
import mattermost_rooms as rooms
import pog

pub fn a_restored_store_forgets_what_waited_test() -> Nil {
  use store, database <- database.with_store
  let #(post, channel, person) = #(
    database.fresh(),
    database.fresh(),
    database.fresh(),
  )
  let user = database.fresh()
  let assert Ok(first) = mattermost.issue_code(store, database.fresh())
  let assert Ok(Some(_)) = mattermost.link(store, first, user)
  let assert Ok(code) = mattermost.issue_code(store, person)
  let assert Ok(Nil) =
    mattermost.accepted(store, post, channel, database.fresh(), person, "s", 1)
  let assert Ok(Nil) = mattermost.move_cursor(store, channel, 5)
  // An earlier run of this database may have left a floor.
  database.forget_floor(database)
  assert mattermost.floor(store) == Ok(0)

  let assert Ok(done) = mattermost.restored(database, overlap_ms: 1000)
  assert done.codes >= 1
  assert done.posts >= 1
  assert done.links >= 1
  assert mattermost.person_of(store, user) == Ok(None)
  assert mattermost.link(store, code, database.fresh()) == Ok(None)
  let assert Ok(pending) = mattermost.pending(store)
  assert !list.any(pending, fn(message) { message.post_id == post })
  let assert Ok(floor) = mattermost.cursor(store, channel)
  assert floor > 1_700_000_000_000
  // A channel that was never read starts at the floor too.
  assert mattermost.cursor(store, database.fresh()) == Ok(floor)

  // A later restore moves the floor, whatever the backup holds of this one.
  let assert Ok(_) = mattermost.restored(database, overlap_ms: 1000)
  let assert Ok(later) = mattermost.cursor(store, channel)
  assert later >= floor
  // The other tests start without a floor.
  database.forget_floor(database)
}

/// An administrator may have closed the channel or removed the thread since the
/// backup, and the mention and the card may have been answered.
pub fn a_restored_store_answers_and_posts_in_no_shared_channel_test() -> Nil {
  use _, database <- database.with_store
  let #(room, root, team) = #(
    database.fresh(),
    database.fresh(),
    database.fresh(),
  )
  assert rooms.set_sharing(database, True) == Ok(Nil)
  assert push.see_group(database, room, "Team", True) == Ok(Nil)
  assert rooms.allow(database, room, Some(team)) == Ok(True)
  assert rooms.set_approval(database, room, True) == Ok(True)
  let assert Ok(Some(open)) = rooms.open(database, room)
  let mention =
    push.TelegramPost(
      "1",
      "",
      "sender",
      "Ann",
      "review",
      open.since_ms,
      Some("review"),
    )
  assert push.telegram(database, room, "", mention, None, []) == Ok(Nil)
  let assert Ok([_, ..]) = push.pending(database)
  let kept = fn(table) {
    let assert Ok(rows) =
      pog.query("select from mattermost." <> table) |> pog.execute(database)
    rows.count
  }
  assert kept("telegram_recent") >= 1
  let assert Ok(session) =
    rooms.thread(database, room, root, database.fresh(), database.fresh())
  assert mattermost_cards.propose(database, session, room, "t", team, "a", "b")
    == Ok(True)
  let slack = database.fresh()
  let listed = rooms.Listed(slack, "Team", True)
  assert rooms.see(database, mattermost.on_slack, [listed]) == Ok(Nil)
  let assert Ok(destination) =
    destinations.add(database, database.fresh(), slack, root, team, "admin")

  let assert Ok(done) = mattermost.restored(database, overlap_ms: 1000)
  assert done.rooms >= 1
  assert done.destinations >= 1
  assert done.cards >= 1
  let assert Ok(known) = rooms.list(database)
  let assert Ok(closed) = list.find(known, fn(one) { one.id == room })
  assert !closed.allowed && closed.team == None && !closed.approval
  assert kept("pushed_mention") == 0
  assert kept("telegram_recent") == 0
  assert mattermost_cards.find(database, session) == Ok(None)
  assert destinations.find(database, destination) == Ok(None)
  // What was said in the thread is still marked as shared.
  let assert Ok(Some(_)) = rooms.mark_of(database, session)
  // The other tests start without a floor.
  database.forget_floor(database)
}
