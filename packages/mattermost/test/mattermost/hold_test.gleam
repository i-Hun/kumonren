import gleam/list
import gleam/option.{None, Some}
import mattermost
import mattermost/database
import mattermost/ports.{Hold}

pub fn a_reason_is_new_once_test() -> Nil {
  use store, _ <- database.with_store
  let channel = database.fresh()
  let hold = fn(reason, seen) {
    mattermost.hold(store, channel, reason, seen_ms: seen)
  }
  assert mattermost.held(store, channel) == Ok(None)
  assert hold(mattermost.sign_in, 5) == Ok(True)
  assert hold(mattermost.sign_in, 7) == Ok(False)
  assert mattermost.held(store, channel)
    == Ok(Some(Hold(mattermost.sign_in, seen_ms: 7)))
  assert hold(mattermost.no_answer, 7) == Ok(True)
  assert hold(mattermost.no_answer, 7) == Ok(False)
  assert mattermost.held(store, channel)
    == Ok(Some(Hold(mattermost.no_answer, seen_ms: 7)))
  assert mattermost.release(store, channel) == Ok(Nil)
  assert mattermost.held(store, channel) == Ok(None)
  assert hold(mattermost.no_answer, 8) == Ok(True)
}

pub fn two_hubs_say_it_once_test() -> Nil {
  use store, _ <- database.with_store
  let channel = database.fresh()
  let answers =
    list.repeat(
      fn() { mattermost.hold(store, channel, mattermost.sign_in, seen_ms: 1) },
      6,
    )
    |> database.at_once
  assert list.count(answers, fn(answer) { answer == Ok(True) }) == 1
  assert list.count(answers, fn(answer) { answer == Ok(False) }) == 5
}

pub fn a_restore_drops_every_hold_test() -> Nil {
  use store, db <- database.with_store
  let channel = database.fresh()
  let assert Ok(True) =
    mattermost.hold(store, channel, mattermost.sign_in, seen_ms: 1)
  let assert Ok(_) = mattermost.restored(db, overlap_ms: 1000)
  assert mattermost.held(store, channel) == Ok(None)
  database.forget_floor(db)
}
