import gleam/list
import gleam/option
import mattermost
import mattermost/database

pub fn a_restored_store_forgets_what_waited_test() -> Nil {
  use store, database <- database.with_store
  let #(post, channel, person) = #(
    database.fresh(),
    database.fresh(),
    database.fresh(),
  )
  let user = database.fresh()
  let assert Ok(first) = mattermost.issue_code(store, database.fresh())
  let assert Ok(option.Some(_)) = mattermost.link(store, first, user)
  let assert Ok(code) = mattermost.issue_code(store, person)
  let assert Ok(Nil) =
    mattermost.accepted(store, post, channel, database.fresh(), person, "s", 1)
  let assert Ok(Nil) = mattermost.move_cursor(store, channel, 5)
  // An earlier run of this database may have left a floor.
  database.forget_floor(database)
  assert mattermost.floor(store) == Ok(0)

  let assert Ok(mattermost.Restored(codes:, links:, posts:)) =
    mattermost.restored(database, overlap_ms: 1000)
  assert codes >= 1
  assert posts >= 1
  assert links >= 1
  assert mattermost.person_of(store, user) == Ok(option.None)
  assert mattermost.link(store, code, database.fresh()) == Ok(option.None)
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
