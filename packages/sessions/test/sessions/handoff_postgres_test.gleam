//// Stop, late writes and a new engine all use the same two locks.

import gleam/erlang/process
import gleam/list
import sessions
import sessions/lock_holder/sql as locks
import sessions/support
import storage

fn open(
  turns: sessions.TurnStore,
  messages: sessions.MessageStore,
) -> #(String, String) {
  let id = support.fresh("session")
  let n = support.message(messages, id, "task")
  #(id, support.open_turn(turns, id, n))
}

/// A session of the person whose sandbox has this name.
fn open_in(
  turns: sessions.TurnStore,
  messages: sessions.MessageStore,
  name: String,
) -> #(String, String) {
  let id = support.fresh("session")
  let sequence = support.message_in(messages, id, name, "task")
  #(id, support.open_turn(turns, id, sequence))
}

pub fn one_engine_releases_and_one_reclaims_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let #(id, turn) = open(turns, messages)
  let old = support.fresh("claim")
  assert sessions.claim_turn(turns, old, 60, sessions.without_sandboxes)
    == Ok(sessions.Claimed(turn, id, "task", 1, ""))
  let _ = support.message(messages, id, "edit")
  let releases =
    support.at_once(list.repeat(
      fn() { sessions.release_claim(database, turn, 1) },
      10,
    ))
  assert list.count(releases, fn(result) { result == Ok(Nil) }) == 1
  assert list.count(releases, fn(result) { result == Error(sessions.ClaimLost) })
    == 9
  assert sessions.claim_turn(turns, old, 60, sessions.without_sandboxes)
    == Error(sessions.ClaimFinished)
  let results =
    support.ids("new", 10)
    |> list.map(fn(key) {
      fn() { sessions.claim_turn(turns, key, 60, sessions.without_sandboxes) }
    })
    |> support.at_once
  assert list.count(results, fn(result) {
      result == Ok(sessions.Claimed(turn, id, "task", 2, ""))
    })
    == 1
  assert list.count(results, fn(result) {
      result == Ok(sessions.NothingToClaim)
    })
    == 9
  assert sessions.complete_turn(turns, turn, 2, "early", "")
    == Ok(sessions.SteeringPending)
  assert sessions.release_claim(database, turn, 1) == Error(sessions.ClaimLost)
  assert sessions.renew_claim(turns, turn, 1, 60) == Error(sessions.ClaimLost)
  assert sessions.renew_claim(turns, turn, 2, 60) == Ok(Nil)
  assert support.kinds(support.events(database, turn))
    == ["turn.opened", "turn.claimed", "turn.released", "turn.claimed"]
}

pub fn release_waits_for_a_held_renewal_then_fences_late_packets_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let session = support.fresh("session")
  let turn = support.claimed_turn(turns, messages, session, "task")
  let reply = process.new_subject()
  let assert Ok(Nil) =
    storage.transaction(database, fn(_) { Nil }, fn(transaction) {
      let assert Ok(_) = sessions.hold_claim(transaction, session, turn, 1, 60)
      process.spawn(fn() {
        process.send(reply, sessions.release_claim(database, turn, 1))
      })
      assert process.receive(reply, within: 100) == Error(Nil)
      Ok(Nil)
    })
  assert process.receive(reply, within: 5000) == Ok(Ok(Nil))
  assert sessions.renew_claim(turns, turn, 1, 60) == Error(sessions.ClaimLost)
  let assert Ok(sessions.Claimed(turn_id:, claim_number: 2, ..)) =
    sessions.claim_turn(
      turns,
      support.fresh("claim"),
      60,
      sessions.without_sandboxes,
    )
  assert turn_id == turn
}

pub fn release_rechecks_the_lease_after_waiting_for_the_lock_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let turn = support.claimed_briefly(turns, messages, support.fresh("session"))
  let reply = process.new_subject()
  let assert Ok(Nil) =
    storage.transaction(database, fn(_) { Nil }, fn(transaction) {
      let assert Ok(_) = locks.hold_turn(transaction, turn)
      process.spawn(fn() {
        process.send(reply, sessions.release_claim(database, turn, 1))
      })
      assert process.receive(reply, within: 1100) == Error(Nil)
      Ok(Nil)
    })
  assert process.receive(reply, within: 5000) == Ok(Error(sessions.ClaimLost))
  assert support.kinds(support.events(database, turn))
    == ["turn.opened", "turn.claimed"]
}

type Race {
  Stop(Result(sessions.StopOutcome, sessions.Refusal))
  Release(Result(Nil, sessions.Refusal))
}

pub fn a_stop_racing_release_never_reopens_the_turn_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let name = support.fresh("sandbox")
  let claim = fn() {
    sessions.claim_turn(
      turns,
      support.fresh("claim"),
      60,
      sessions.with_sandboxes,
    )
  }
  let #(id, turn) = open_in(turns, messages, name)
  assert claim() == Ok(sessions.Claimed(turn, id, "task", 1, name))
  support.crowd(turns, messages, name)
  let #(other, waiting) = open_in(turns, messages, name)
  let results =
    support.at_once([
      fn() { Release(sessions.release_claim(database, turn, 1)) },
      fn() { Stop(sessions.stop_turn(turns, id, turn)) },
    ])
  case list.contains(results, Stop(Ok(sessions.StopAsked))) {
    True -> {
      assert list.contains(results, Release(Error(sessions.TurnStopped)))
      assert claim() == Ok(sessions.NothingToClaim)
      assert sessions.confirm_stop(turns, turn, 1) == Ok(sessions.StopConfirmed)
    }
    False -> {
      assert list.contains(results, Stop(Ok(sessions.StoppedNow)))
      assert list.contains(results, Release(Ok(Nil)))
    }
  }
  assert support.state(turns, id) == sessions.Stopped
  assert claim() == Ok(sessions.Claimed(waiting, other, "task", 1, name))
  assert sessions.release_claim(database, turn, 1) == Error(sessions.ClaimLost)
}
