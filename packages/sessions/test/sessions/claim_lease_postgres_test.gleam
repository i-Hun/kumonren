//// The lease of a claim on a real PostgreSQL. A lease runs out here as it does
//// in life: it lasts one second and the test waits.

import audit
import gleam/dict
import gleam/erlang/process
import gleam/list
import gleam/option.{Some}
import gleam/result
import gleam/string
import pog
import sessions
import sessions/lock_holder/sql as lock_holder
import sessions/support
import storage

const second = 1

const minute = 60

fn wait_for_the_end_of_a_short_lease() -> Nil {
  process.sleep(1100)
}

/// A new turn, alone in the queue and not claimed yet.
fn waiting_turn(
  turns: sessions.TurnStore,
  messages: sessions.MessageStore,
  session_id: String,
) -> String {
  support.drain(turns, 1)
  let sequence = support.message(messages, session_id, "the question")
  support.open_turn(turns, session_id, sequence)
}

type NoClaim {
  NothingToClaim
}

fn claim(
  turns: sessions.TurnStore,
  key: String,
  lease_seconds: Int,
) -> Result(#(String, Int), NoClaim) {
  case
    sessions.claim_turn(turns, key, lease_seconds, sessions.without_sandboxes)
  {
    Ok(sessions.Claimed(turn_id:, claim_number:, ..)) ->
      Ok(#(turn_id, claim_number))
    Ok(sessions.NothingToClaim) -> Error(NothingToClaim)
    Error(refusal) -> panic as { "claim refused: " <> string.inspect(refusal) }
  }
}

fn complete(
  turns: sessions.TurnStore,
  turn_id: String,
  claim_number: Int,
) -> Result(sessions.Completed, sessions.Refusal) {
  sessions.complete_turn(
    turns,
    turn_id:,
    claim_number:,
    answer: "the answer",
    private_draft: "",
  )
}

fn fail(
  turns: sessions.TurnStore,
  turn_id: String,
  claim_number: Int,
) -> Result(sessions.Failed, sessions.Refusal) {
  sessions.fail_turn(turns, turn_id:, claim_number:, code: "engine_crashed")
}

fn renew(
  turns: sessions.TurnStore,
  turn_id: String,
  claim_number: Int,
  lease_seconds: Int,
) -> Result(Nil, sessions.Refusal) {
  sessions.renew_claim(turns, turn_id:, claim_number:, lease_seconds:)
}

pub fn an_expired_turn_goes_to_another_engine_test() -> Nil {
  use turns, messages, database <- support.with_turns
  let session_id = support.fresh("session")
  let turn_id = waiting_turn(turns, messages, session_id)
  assert claim(turns, support.fresh("old"), second) == Ok(#(turn_id, 1))
  wait_for_the_end_of_a_short_lease()
  assert claim(turns, support.fresh("new"), minute) == Ok(#(turn_id, 2))

  assert complete(turns, turn_id, 1) == Error(sessions.ClaimLost)
  assert fail(turns, turn_id, 1) == Error(sessions.ClaimLost)
  assert renew(turns, turn_id, 1, minute) == Error(sessions.ClaimLost)

  assert complete(turns, turn_id, 2) == Ok(sessions.Completed)
  assert complete(turns, turn_id, 1) == Error(sessions.ClaimLost)
  let assert Ok([entry]) = sessions.read_session(turns, session_id:)
  assert entry.turn
    == Some(sessions.Turn(
      turn_id,
      sessions.Done(answer: "the answer", private_draft: ""),
    ))
  let events = support.events(database, turn_id)
  assert support.kinds(events)
    == ["turn.opened", "turn.claimed", "turn.claimed", "turn.done"]
  assert list.filter_map(events, support.number_fact(_, "claim_number"))
    == [1, 2]
}

pub fn an_expired_lease_is_lost_before_anyone_takes_it_test() -> Nil {
  use turns, messages, database <- support.with_turns
  let turn_id = waiting_turn(turns, messages, support.fresh("session"))
  assert claim(turns, support.fresh("engine"), second) == Ok(#(turn_id, 1))
  wait_for_the_end_of_a_short_lease()
  assert complete(turns, turn_id, 1) == Error(sessions.ClaimLost)
  assert fail(turns, turn_id, 1) == Error(sessions.ClaimLost)
  assert renew(turns, turn_id, 1, minute) == Error(sessions.ClaimLost)
  assert support.kinds(support.events(database, turn_id))
    == ["turn.opened", "turn.claimed"]
}

pub fn a_missing_parent_ends_the_lookup_before_a_turn_lock_test() -> Nil {
  use turns, _, database <- support.with_turns
  let missing = support.fresh("missing")
  let result = process.new_subject()
  let observed = {
    use transaction <- storage.transaction(database, on_failure: fn(_) { Nil })
    let assert Ok(_) = lock_holder.block_turn_writes(transaction)
    process.spawn(fn() { process.send(result, fail(turns, missing, 1)) })
    // A second SELECT FOR UPDATE would wait for this transaction to end.
    process.receive(result, within: 2000)
  }
  assert observed == Ok(Error(sessions.UnknownTurn))
}

/// The request arrives in time and waits for the row lock until the lease is
/// over, so only a clock read under the lock refuses it.
pub fn a_lease_that_ends_during_the_wait_for_the_lock_is_lost_test() -> Nil {
  use turns, messages, database <- support.with_turns
  let turn_id = waiting_turn(turns, messages, support.fresh("session"))
  assert claim(turns, support.fresh("engine"), second) == Ok(#(turn_id, 1))
  let locked = process.new_subject()
  process.spawn(fn() {
    storage.transaction(
      database,
      on_failure: fn(_) { Nil },
      run: fn(transaction) {
        let assert Ok(_) = lock_holder.hold_turn(transaction, turn_id)
        process.send(locked, Nil)
        wait_for_the_end_of_a_short_lease()
        Ok(Nil)
      },
    )
  })
  let assert Ok(Nil) = process.receive(locked, within: 900)
  assert complete(turns, turn_id, 1) == Error(sessions.ClaimLost)
}

pub fn one_of_many_engines_takes_an_expired_turn_test() -> Nil {
  use turns, messages, _ <- support.with_turns
  let turn_id = waiting_turn(turns, messages, support.fresh("session"))
  assert claim(turns, support.fresh("old"), second) == Ok(#(turn_id, 1))
  wait_for_the_end_of_a_short_lease()
  let results =
    support.ids("engine", 20)
    |> list.map(fn(key) { fn() { claim(turns, key, minute) } })
    |> support.at_once
  assert list.count(results, fn(result) { result == Ok(#(turn_id, 2)) }) == 1
  assert list.count(results, fn(result) { result == Error(NothingToClaim) })
    == 19
}

pub fn a_renewed_lease_outlives_the_first_limit_test() -> Nil {
  use turns, messages, database <- support.with_turns
  let turn_id = waiting_turn(turns, messages, support.fresh("session"))
  assert claim(turns, support.fresh("engine"), second) == Ok(#(turn_id, 1))
  assert renew(turns, turn_id, 1, minute) == Ok(Nil)
  // A shorter renewal does not bring the end closer.
  assert renew(turns, turn_id, 1, second) == Ok(Nil)
  wait_for_the_end_of_a_short_lease()
  assert claim(turns, support.fresh("other"), minute) == Error(NothingToClaim)
  assert complete(turns, turn_id, 1) == Ok(sessions.Completed)
  assert support.kinds(support.events(database, turn_id))
    == ["turn.opened", "turn.claimed", "turn.done"]
}

pub fn renew_refusals_test() -> Nil {
  use turns, messages, _ <- support.with_turns
  let turn_id = waiting_turn(turns, messages, support.fresh("session"))
  assert renew(turns, support.fresh("turn"), 1, minute)
    == Error(sessions.UnknownTurn)
  assert renew(turns, turn_id, 1, minute) == Error(sessions.NotClaimed)
  assert claim(turns, support.fresh("engine"), minute) == Ok(#(turn_id, 1))
  assert renew(turns, turn_id, 2, minute) == Error(sessions.ClaimLost)
  assert complete(turns, turn_id, 1) == Ok(sessions.Completed)
  assert renew(turns, turn_id, 1, minute) == Error(sessions.TurnFinished)
}

fn await_blocked_claim(transaction: pog.Connection, attempts: Int) -> Nil {
  let assert Ok(waiting) = lock_holder.waiting_on_us(transaction)
  case waiting.rows {
    [] if attempts > 0 -> {
      process.sleep(10)
      await_blocked_claim(transaction, attempts - 1)
    }
    _ -> {
      assert waiting.count == 1
    }
  }
}

pub fn a_retry_before_commit_recovers_the_original_lease_test() -> Nil {
  use turns, messages, database <- support.with_turns
  let session = support.fresh("session")
  let turn = waiting_turn(turns, messages, session)
  let key = support.fresh("worker")
  let request = fn() {
    sessions.claim_turn(turns, key, minute, sessions.without_sandboxes)
  }
  let first = process.new_subject()
  let during = {
    use transaction <- storage.transaction(database, fn(_) { Nil })
    // Hold the audit counter: the first claim reserves the only turn, then
    // waits to record turn.claimed. A proxy times out before it commits.
    let assert Ok(Nil) =
      audit.record(transaction, audit.Event(turn, "step", dict.new()))
    process.spawn(fn() { process.send(first, request()) })
    await_blocked_claim(transaction, 200)
    let retry = request()
    assert sessions.claim_turn(
        turns,
        support.fresh("other"),
        minute,
        sessions.without_sandboxes,
      )
      == Ok(sessions.NothingToClaim)
    Ok(retry)
  }
  let lease = Ok(sessions.Claimed(turn, session, "the question", 1, ""))
  assert process.receive(first, within: 2000) == Ok(lease)
  assert during == Ok(Error(sessions.TryAgain))
  assert request() == lease
  assert support.kinds(support.events(database, turn))
    == ["turn.opened", "step", "turn.claimed"]
}

pub fn a_live_turn_is_not_given_away_test() -> Nil {
  use turns, messages, database <- support.with_turns
  let turn_id = waiting_turn(turns, messages, support.fresh("session"))
  let key = support.fresh("engine")
  assert claim(turns, key, second) == Ok(#(turn_id, 1))
  assert claim(turns, support.fresh("other"), minute) == Error(NothingToClaim)
  // A repeat gets the same claim and writes nothing, not even a longer lease.
  assert claim(turns, key, minute) == Ok(#(turn_id, 1))
  assert support.kinds(support.events(database, turn_id))
    == ["turn.opened", "turn.claimed"]
  wait_for_the_end_of_a_short_lease()
  assert sessions.claim_turn(turns, key, minute, sessions.without_sandboxes)
    == Error(sessions.ClaimFinished)
  assert claim(turns, support.fresh("new"), minute) == Ok(#(turn_id, 2))
  assert complete(turns, turn_id, 1) == Error(sessions.ClaimLost)
  assert support.kinds(support.events(database, turn_id))
    == ["turn.opened", "turn.claimed", "turn.claimed"]
  assert complete(turns, turn_id, 2) == Ok(sessions.Completed)
}

pub fn an_old_key_cannot_take_another_turn_after_takeover_test() -> Nil {
  use turns, messages, _ <- support.with_turns
  let turn_id = waiting_turn(turns, messages, support.fresh("session"))
  let old = support.fresh("old")
  assert claim(turns, old, second) == Ok(#(turn_id, 1))
  wait_for_the_end_of_a_short_lease()
  assert claim(turns, support.fresh("new"), minute) == Ok(#(turn_id, 2))
  let other = waiting_turn(turns, messages, support.fresh("session"))
  assert sessions.claim_turn(turns, old, minute, sessions.without_sandboxes)
    == Error(sessions.ClaimFinished)
  assert claim(turns, support.fresh("fresh"), minute) == Ok(#(other, 1))
}

type Race {
  Claim(Result(#(String, Int), NoClaim))
  Answer(Result(sessions.Completed, sessions.Refusal))
}

/// The old owner answers at the very end of its lease, while others already ask
/// for the turn.
pub fn takeover_and_the_old_answer_never_both_win_test() -> Nil {
  use turns, messages, _ <- support.with_turns
  use offset_ms <- list.each([980, 990, 995, 1000, 1005, 1010])
  let turn_id = waiting_turn(turns, messages, support.fresh("session"))
  assert claim(turns, support.fresh("old"), second) == Ok(#(turn_id, 1))
  process.sleep(offset_ms)
  let takeover = fn(key) { fn() { Claim(claim(turns, key, minute)) } }
  let results =
    support.at_once([
      fn() { Answer(complete(turns, turn_id, 1)) },
      ..list.map(support.ids("new", 4), takeover)
    ])
  let answered = list.contains(results, Answer(Ok(sessions.Completed)))
  let refused = list.contains(results, Answer(Error(sessions.ClaimLost)))
  let taken =
    list.count(results, fn(result) { result == Claim(Ok(#(turn_id, 2))) })
  case answered {
    True -> {
      assert taken == 0
      assert claim(turns, support.fresh("late"), minute)
        == Error(NothingToClaim)
    }
    False -> {
      assert refused
      // Every engine may have asked just before the end of the lease.
      let late = case taken {
        0 -> {
          wait_for_the_end_of_a_short_lease()
          claim(turns, support.fresh("late"), minute)
        }
        _ -> Error(NothingToClaim)
      }
      assert taken == 1 || late == Ok(#(turn_id, 2))
      assert complete(turns, turn_id, 2) == Ok(sessions.Completed)
    }
  }
}

fn hold(
  database: pog.Connection,
  session_id: String,
  turn_id: String,
  claim_number: Int,
  during: fn() -> a,
) -> Result(a, sessions.Refusal) {
  storage.transaction(
    database,
    on_failure: fn(_) { sessions.TryAgain },
    run: fn(transaction) {
      use _ <- result.try(sessions.hold_claim(
        transaction,
        session_id:,
        turn_id:,
        claim_number:,
        lease_seconds: minute,
      ))
      Ok(during())
    },
  )
}

pub fn a_held_claim_extends_the_lease_and_a_lost_one_is_refused_test() -> Nil {
  use turns, messages, database <- support.with_turns
  let session_id = support.fresh("session")
  let turn_id = waiting_turn(turns, messages, session_id)
  assert claim(turns, support.fresh("old"), second) == Ok(#(turn_id, 1))
  assert hold(database, session_id, turn_id, 1, fn() { Nil }) == Ok(Nil)
  wait_for_the_end_of_a_short_lease()
  assert renew(turns, turn_id, 1, second) == Ok(Nil)
  assert hold(database, session_id, turn_id, 2, fn() { Nil })
    == Error(sessions.ClaimLost)

  assert fail(turns, turn_id, 1) == Ok(sessions.TurnFailed)
  assert hold(database, session_id, turn_id, 1, fn() { Nil })
    == Error(sessions.TurnFinished)
}

/// What the caller writes belongs to the claim: nobody ends the turn between
/// the check and the end of the transaction.
pub fn the_turn_stays_locked_until_the_transaction_ends_test() -> Nil {
  use turns, messages, database <- support.with_turns
  let session_id = support.fresh("session")
  let turn_id = waiting_turn(turns, messages, session_id)
  assert claim(turns, support.fresh("engine"), minute) == Ok(#(turn_id, 1))
  let ended = process.new_subject()
  let during = fn() {
    process.spawn(fn() { process.send(ended, fail(turns, turn_id, 1)) })
    process.receive(ended, within: 300)
  }
  assert hold(database, session_id, turn_id, 1, during) == Ok(Error(Nil))
  assert process.receive(ended, within: 5000) == Ok(Ok(sessions.TurnFailed))
}
