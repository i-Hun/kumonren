import gleam/int
import gleam/list
import gleam/option.{None, Some}
import mattermost
import mattermost/database
import mattermost/database/sql
import mattermost/ports.{Held, Hold}

const day = 86_400

pub fn a_reason_is_new_once_test() -> Nil {
  use store, _ <- database.with_store
  let channel = database.fresh()
  let hold = fn(reason, seen) {
    let assert Ok(Held(wait:, seconds: _)) =
      mattermost.hold(store, channel, reason, seen_ms: seen)
    wait == mattermost.begun
  }
  assert mattermost.held(store, channel) == Ok(None)
  assert hold(mattermost.sign_in, 5)
  assert !hold(mattermost.sign_in, 7)
  assert mattermost.held(store, channel)
    == Ok(Some(Hold(mattermost.sign_in, seen_ms: 7)))
  assert hold(mattermost.no_answer, 7)
  assert !hold(mattermost.no_answer, 7)
  assert mattermost.held(store, channel)
    == Ok(Some(Hold(mattermost.no_answer, seen_ms: 7)))
  assert mattermost.release(store, channel) == Ok(Nil)
  assert mattermost.held(store, channel) == Ok(None)
  assert hold(mattermost.no_answer, 8)
}

pub fn a_reason_counts_from_its_own_beginning_test() -> Nil {
  use store, database <- database.with_store
  let channel = database.fresh()
  let hold = fn(reason) {
    let assert Ok(Held(wait:, seconds:)) =
      mattermost.hold(store, channel, reason, seen_ms: 1)
    // A test never takes an hour, and the row gets three days older.
    #(wait == mattermost.begun, seconds >= 3 * day, seconds < 3 * day + 3600)
  }
  let age = fn() { sql.age_hold(database, channel, int.to_float(3 * day)) }
  assert hold(mattermost.sign_in) == #(True, False, True)
  let assert Ok(_) = age()
  assert hold(mattermost.sign_in) == #(False, True, True)
  assert hold(mattermost.no_answer) == #(True, False, True)
  let assert Ok(_) = age()
  assert hold(mattermost.no_answer) == #(False, True, True)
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
  let news =
    list.map(answers, fn(answer) {
      let assert Ok(Held(wait:, seconds: _)) = answer
      wait == mattermost.begun
    })
  assert list.count(news, fn(is_new) { is_new }) == 1
  assert list.count(news, fn(is_new) { !is_new }) == 5
}

pub fn a_restore_drops_every_hold_test() -> Nil {
  use store, database <- database.with_store
  let channel = database.fresh()
  let assert Ok(Held(wait: ports.Begun, seconds: _)) =
    mattermost.hold(store, channel, mattermost.sign_in, seen_ms: 1)
  let assert Ok(_) = mattermost.restored(database, overlap_ms: 1000)
  assert mattermost.held(store, channel) == Ok(None)
  database.forget_floor(database)
}
