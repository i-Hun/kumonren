//// The hub ends turns of silent engines on a real PostgreSQL.

import gleam/list
import gleam/option.{None, Some}
import gleam/result
import sessions
import sessions/support

pub fn a_silent_engine_loses_the_turn_only_after_its_lease_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  support.close_all(turns)
  let session_id = support.fresh("session")
  let turn_id = support.claimed_briefly(turns, messages, session_id)
  // A turn that nobody asked to stop is not closed after its lease.
  let other_session = support.fresh("session")
  let other = support.claimed_briefly(turns, messages, other_session)
  assert sessions.stop_turn(turns, session_id:, turn_id:)
    == Ok(sessions.StopAsked)
  assert sessions.close_stopped(turns) == Ok(None)
  support.wait_for_the_end_of_a_short_lease()
  // The older turn must stop, and it does not keep the next engine waiting.
  let assert Ok(sessions.Claimed(turn_id: next, claim_number: 2, ..)) =
    sessions.claim_turn(
      turns,
      claim_key: support.fresh("worker"),
      lease_seconds: 60,
      sandboxes: sessions.without_sandboxes,
    )
  assert next == other
  assert sessions.close_stopped(turns) == Ok(Some(turn_id))
  assert sessions.close_stopped(turns) == Ok(None)
  assert support.state(turns, session_id) == sessions.Stopped
  assert support.state(turns, other_session) == sessions.Running

  let confirm = fn() { sessions.confirm_stop(turns, turn_id:, claim_number: 1) }
  assert confirm() == Ok(sessions.StopConfirmedBefore)
  let events = support.events(database, turn_id)
  assert support.kinds(events)
    == ["turn.opened", "turn.claimed", "turn.stop_requested", "turn.stopped"]
  let assert Ok(last) = list.last(events)
  assert support.code_fact(last, "by") == Ok("lease")
}

/// An engine, a person and the hub end the same turns at the same moment.
pub fn a_stopped_turn_ends_once_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  support.close_all(turns)
  let asked =
    list.map(support.ids("session", 12), fn(session_id) {
      let turn_id = support.claimed_briefly(turns, messages, session_id)
      assert sessions.stop_turn(turns, session_id:, turn_id:)
        == Ok(sessions.StopAsked)
      #(session_id, turn_id)
    })
  support.wait_for_the_end_of_a_short_lease()
  let close = fn() { sessions.close_stopped(turns) |> result.replace(Nil) }
  use #(session_id, turn_id) <- list.each(asked)
  let confirm = fn() {
    sessions.confirm_stop(turns, turn_id:, claim_number: 1)
    |> result.replace(Nil)
  }
  let stop = fn() {
    let outcome = sessions.stop_turn(turns, session_id:, turn_id:)
    assert outcome == Ok(sessions.StoppedNow)
    Ok(Nil)
  }
  let results = support.at_once([close, confirm, stop, close, stop, confirm])
  assert list.all(results, fn(result) { result == Ok(Nil) })
  assert support.state(turns, session_id) == sessions.Stopped
  assert support.kinds(support.events(database, turn_id))
    == ["turn.opened", "turn.claimed", "turn.stop_requested", "turn.stopped"]
}
