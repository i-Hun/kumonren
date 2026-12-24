import gleam/list
import gleam/option
import mattermost
import mattermost/database.{fresh, with_store}

pub fn a_restored_store_forgets_what_waited_test() {
  use store, db <- with_store
  let #(post, channel, person) = #(fresh(), fresh(), fresh())
  let assert Ok(code) = mattermost.issue_code(store, person)
  let assert Ok(Nil) =
    mattermost.accepted(store, post, channel, fresh(), person, "s", 1)
  let assert Ok(Nil) = mattermost.move_cursor(store, channel, 5)
  // An earlier run of this database may have left a floor.
  database.forget_floor(db)
  assert mattermost.serving(store) == Ok(0)

  let assert Ok(mattermost.Restored(codes:, posts:)) =
    mattermost.restored(db, overlap_ms: 1000)
  assert codes >= 1
  assert posts >= 1
  assert mattermost.link(store, code, fresh()) == Ok(option.None)
  let assert Ok(pending) = mattermost.pending(store)
  assert !list.any(pending, fn(message) { message.post_id == post })
  let assert Ok(floor) = mattermost.cursor(store, channel)
  assert floor > 1_700_000_000_000
  // A channel that was never read starts at the floor too.
  assert mattermost.cursor(store, fresh()) == Ok(floor)

  // Again, with nothing having run: nothing changes.
  assert mattermost.restored(db, overlap_ms: 1000)
    == Ok(mattermost.Restored(codes: 0, posts: 0))
  assert mattermost.cursor(store, channel) == Ok(floor)

  // After the bot has read, a restore of a later backup moves the floor.
  assert mattermost.serving(store) == Ok(floor)
  let assert Ok(_) = mattermost.restored(db, overlap_ms: 1000)
  let assert Ok(later) = mattermost.cursor(store, channel)
  assert later > floor
  // The other tests start without a floor.
  database.forget_floor(db)
}
