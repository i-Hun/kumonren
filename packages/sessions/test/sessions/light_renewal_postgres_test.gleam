//// A renewal is the most frequent write of an installation: what it does not
//// wait for and does not write, and what still stops it.

import gleam/erlang/process
import gleam/list
import pog
import sessions
import sessions/forced_end/sql as forced
import sessions/lock_holder/sql as locks
import sessions/support
import storage

fn claimed(
  run: fn(sessions.TurnStore, pog.Connection, String, String) -> Nil,
) -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let session_id = support.fresh("session")
  let turn_id = support.claimed_turn(turns, messages, session_id, "task")
  run(turns, database, session_id, turn_id)
}

fn renew(
  turns: sessions.TurnStore,
  turn_id: String,
  lease_seconds: Int,
) -> Result(Nil, sessions.Refusal) {
  sessions.renew_claim(turns, turn_id:, claim_number: 1, lease_seconds:)
}

fn lease(database: pog.Connection, turn_id: String) -> locks.ReadLeaseRow {
  let assert Ok(pog.Returned(rows: [row], ..)) =
    locks.read_lease(database, turn_id)
  row
}

pub fn a_renewal_does_not_wait_for_the_session_test() -> Nil {
  use turns, database, _, turn_id <- claimed
  let renewed = process.new_subject()
  let assert Ok(Nil) =
    storage.transaction(database, fn(_) { Nil }, fn(transaction) {
      let assert Ok(_) = locks.hold_session(transaction, turn_id)
      process.spawn(fn() { process.send(renewed, renew(turns, turn_id, 600)) })
      assert process.receive(renewed, within: 2000) == Ok(Ok(Nil))
      Ok(Nil)
    })
  Nil
}

pub fn a_lease_that_was_just_moved_is_not_written_again_test() -> Nil {
  use turns, database, session_id, turn_id <- claimed
  let hold = fn() {
    let assert Ok(Nil) =
      storage.transaction(database, fn(_) { Nil }, fn(transaction) {
        let assert Ok(_) =
          sessions.hold_claim(
            transaction,
            session_id:,
            turn_id:,
            claim_number: 1,
            lease_seconds: 600,
          )
        Ok(Nil)
      })
    Nil
  }
  assert renew(turns, turn_id, 600) == Ok(Nil)
  let moved = lease(database, turn_id)
  assert moved.milliseconds > 590_000
  assert renew(turns, turn_id, 600) == Ok(Nil)
  hold()
  assert lease(database, turn_id).version == moved.version
  // More than a tenth of the length is gone.
  assert renew(turns, turn_id, 700) == Ok(Nil)
  let longer = lease(database, turn_id)
  assert longer.version != moved.version
  assert longer.milliseconds > 690_000
}

pub fn a_held_claim_moves_an_old_lease_test() -> Nil {
  use _, database, session_id, turn_id <- claimed
  let assert Ok(Nil) =
    storage.transaction(database, fn(_) { Nil }, fn(transaction) {
      let assert Ok(_) =
        sessions.hold_claim(
          transaction,
          session_id:,
          turn_id:,
          claim_number: 1,
          lease_seconds: 600,
        )
      Ok(Nil)
    })
  assert lease(database, turn_id).milliseconds > 590_000
}

/// The renewal finds the turn running and waits for its lock. What the holder
/// did meanwhile decides.
pub fn a_renewal_that_waited_sees_the_end_of_the_claim_test() -> Nil {
  use turns, database, _, turn_id <- claimed
  let renewed = process.new_subject()
  let assert Ok(Nil) =
    storage.transaction(database, fn(_) { Nil }, fn(transaction) {
      let assert Ok(_) = locks.hold_turn(transaction, turn_id)
      process.spawn(fn() { process.send(renewed, renew(turns, turn_id, 600)) })
      assert process.receive(renewed, within: 100) == Error(Nil)
      let assert Ok(_) = forced.expire_lease(transaction, turn_id)
      Ok(Nil)
    })
  assert process.receive(renewed, within: 5000) == Ok(Error(sessions.ClaimLost))
}

/// Session before turn: whoever waits for the session keeps the turn free, or
/// two of them could wait for each other.
pub fn a_claim_waits_for_the_session_without_the_turn_test() -> Nil {
  use _, database, session_id, turn_id <- claimed
  let locked = process.new_subject()
  let assert Ok(Nil) =
    storage.transaction(database, fn(_) { Nil }, fn(transaction) {
      let assert Ok(_) = locks.hold_session(transaction, turn_id)
      process.spawn(fn() {
        storage.transaction(
          database,
          fn(_) { sessions.TryAgain },
          fn(transaction) {
            sessions.lock_claim(transaction, session_id, turn_id, 1)
          },
        )
        |> process.send(locked, _)
      })
      assert process.receive(locked, within: 200) == Error(Nil)
      let assert Ok(pog.Returned(rows: [_], ..)) =
        locks.free_turn(transaction, turn_id)
      // The end of the lease commits with the lock that they wait for.
      let assert Ok(_) = forced.expire_lease(transaction, turn_id)
      Ok(Nil)
    })
  let assert Ok(Error(refusal)) = process.receive(locked, within: 5000)
  assert refusal == sessions.ClaimLost
}

/// Nobody changes the turn meanwhile, so only a clock read after the wait
/// refuses the claim.
pub fn a_claim_whose_lease_ends_during_the_wait_is_lost_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let session_id = support.fresh("session")
  let turn_id = support.claimed_briefly(turns, messages, session_id)
  let locked = process.new_subject()
  let assert Ok(Nil) =
    storage.transaction(database, fn(_) { Nil }, fn(transaction) {
      let assert Ok(_) = locks.hold_turn(transaction, turn_id)
      process.spawn(fn() {
        storage.transaction(
          database,
          fn(_) { sessions.TryAgain },
          fn(transaction) {
            sessions.lock_claim(transaction, session_id, turn_id, 1) |> replaced
          },
        )
        |> process.send(locked, _)
      })
      support.wait_for_the_end_of_a_short_lease()
      Ok(Nil)
    })
  assert process.receive(locked, within: 5000) == Ok(Error(sessions.ClaimLost))
}

pub fn a_locked_claim_keeps_both_rows_test() -> Nil {
  use _, database, session_id, turn_id <- claimed
  let waiting = process.new_subject()
  let assert Ok(Nil) =
    storage.transaction(database, fn(_) { Nil }, fn(transaction) {
      let assert Ok(_) =
        sessions.lock_claim(transaction, session_id, turn_id, 1)
      let assert Ok(pog.Returned(rows: [], ..)) =
        locks.free_turn(database, turn_id)
      process.spawn(fn() {
        process.send(waiting, locks.hold_session(database, turn_id))
      })
      support.await_waiter(transaction, 200)
      assert process.receive(waiting, within: 200) == Error(Nil)
      Ok(Nil)
    })
  let assert Ok(Ok(pog.Returned(rows: [row], ..))) =
    process.receive(waiting, within: 5000)
  assert row.session_id == session_id
}

pub fn a_claim_of_another_session_is_unknown_test() -> Nil {
  use _, database, _, turn_id <- claimed
  let assert Error(refusal) =
    storage.transaction(database, fn(_) { sessions.TryAgain }, fn(transaction) {
      sessions.lock_claim(transaction, "other", turn_id, 1)
    })
  assert refusal == sessions.UnknownTurn
}

/// Everything that locks a turn at the same time: a deadlock would answer
/// `TryAgain`.
pub fn renewals_and_writers_never_wait_for_each_other_test() -> Nil {
  use turns, database, session_id, turn_id <- claimed
  let hold = fn() {
    storage.transaction(database, fn(_) { sessions.TryAgain }, fn(transaction) {
      sessions.hold_claim(
        transaction,
        session_id:,
        turn_id:,
        claim_number: 1,
        lease_seconds: 600,
      )
      |> replaced
    })
  }
  use round <- list.each([1, 2, 3, 4, 5, 6, 7, 8])
  let jobs =
    list.repeat(fn() { renew(turns, turn_id, 600 + round * 100) }, 5)
    |> list.append(list.repeat(hold, 5))
  assert support.at_once(jobs) == list.repeat(Ok(Nil), 10)
}

fn replaced(
  held: Result(sessions.Inbox, sessions.Refusal),
) -> Result(Nil, sessions.Refusal) {
  case held {
    Ok(_) -> Ok(Nil)
    Error(refusal) -> Error(refusal)
  }
}

/// A holder that only locks leaves the row as it was, so PostgreSQL does not
/// evaluate the condition of the waiting renewal again.
pub fn a_renewal_whose_lease_ends_during_the_wait_is_lost_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let session_id = support.fresh("session")
  let turn_id = support.claimed_briefly(turns, messages, session_id)
  let renewed = process.new_subject()
  let assert Ok(Nil) =
    storage.transaction(database, fn(_) { Nil }, fn(transaction) {
      let assert Ok(_) = locks.hold_turn(transaction, turn_id)
      process.spawn(fn() { process.send(renewed, renew(turns, turn_id, 600)) })
      assert process.receive(renewed, within: 100) == Error(Nil)
      support.wait_for_the_end_of_a_short_lease()
      Ok(Nil)
    })
  assert process.receive(renewed, within: 5000) == Ok(Error(sessions.ClaimLost))
}
