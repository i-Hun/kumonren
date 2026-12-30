//// Whoever wants to hear of the end of a turn, on a real PostgreSQL.

import gleam/erlang/process
import gleam/option.{type Option, None, Some}
import sessions.{type Ending, type MessageStore, type TurnStore}
import sessions/support
import storage

/// A store that tells the test what it tells, and answers `answer`.
fn with_listener(
  answer: Result(Nil, storage.Failure),
  run: fn(TurnStore, MessageStore, fn() -> Option(#(String, String, Ending))) ->
    Nil,
) -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let told = process.new_subject()
  let telling =
    sessions.postgres_turns_telling(
      database,
      sessions.turns_per_person,
      fn(_, _) { Ok(False) },
      fn(_tx, session_id, turn_id, ending) {
        process.send(told, #(session_id, turn_id, ending))
        answer
      },
    )
  run(telling, messages, fn() {
    process.receive(told, within: 0) |> option.from_result
  })
}

/// Whether this is among what was told: other tests leave silent engines too.
fn hears(
  told: fn() -> Option(#(String, String, Ending)),
  end: #(String, String, Ending),
) -> Bool {
  case told() {
    Some(other) if other == end -> True
    Some(_) -> hears(told, end)
    None -> False
  }
}

fn complete(
  turns: TurnStore,
  turn_id: String,
) -> Result(sessions.Completed, sessions.Refusal) {
  sessions.complete_turn(
    turns,
    turn_id:,
    claim_number: 1,
    answer: "the answer",
    private_draft: "",
  )
}

pub fn every_end_is_told_once_test() -> Nil {
  use turns, messages, told <- with_listener(Ok(Nil))
  let session = support.fresh("s")
  let done = support.claimed_turn(turns, messages, session, "answer me")
  assert complete(turns, done) == Ok(sessions.Completed)
  assert told() == Some(#(session, done, sessions.EndedDone))
  // The engine did not hear the first answer.
  assert complete(turns, done) == Ok(sessions.CompletedBefore)
  assert told() == None

  let failed = support.claimed_turn(turns, messages, session, "fail")
  assert sessions.fail_turn(
      turns,
      turn_id: failed,
      claim_number: 1,
      code: "broken",
    )
    == Ok(sessions.TurnFailed)
  assert told() == Some(#(session, failed, sessions.EndedFailed))
}

pub fn a_stopped_turn_is_told_when_it_ends_test() -> Nil {
  use turns, messages, told <- with_listener(Ok(Nil))
  let session = support.fresh("s")
  let stop = fn(turn_id) {
    sessions.stop_turn(turns, session_id: session, turn_id:)
  }
  let held = support.claimed_turn(turns, messages, session, "stop me")
  assert stop(held) == Ok(sessions.StopAsked)
  assert told() == None
  assert sessions.confirm_stop(turns, turn_id: held, claim_number: 1)
    == Ok(sessions.StopConfirmed)
  assert told() == Some(#(session, held, sessions.EndedStopped))

  // Nobody holds this one.
  let sequence = support.message(messages, session, "never begun")
  let waiting = support.open_turn(turns, session, sequence)
  assert stop(waiting) == Ok(sessions.StoppedNow)
  assert told() == Some(#(session, waiting, sessions.EndedStopped))

  // The engine of this one is silent.
  let silent = support.fresh("s")
  let lost = support.claimed_briefly(turns, messages, silent)
  assert sessions.stop_turn(turns, session_id: silent, turn_id: lost)
    == Ok(sessions.StopAsked)
  support.wait_for_the_end_of_a_short_lease()
  support.close_all(turns)
  assert hears(told, #(silent, lost, sessions.EndedStopped))
}

pub fn an_update_due_from_the_app_keeps_the_turn_open_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let session = support.fresh("s")
  let turn = support.claimed_turn(turns, messages, session, "answer me")
  let checking =
    sessions.postgres_turns_telling(
      database,
      sessions.turns_per_person,
      fn(_, pending_turn) { Ok(pending_turn == turn) },
      fn(_, _, _, _) { Error(storage.Defect("ended with an update due")) },
    )
  assert complete(checking, turn) == Ok(sessions.SteeringPending)
  assert support.state(turns, session) == sessions.Running
  assert complete(turns, turn) == Ok(sessions.Completed)
}

pub fn an_unavailable_store_leaves_both_kinds_of_end_running_test() -> Nil {
  assert_end_rolls_back(storage.Unavailable, sessions.TryAgain)
}

pub fn a_store_defect_leaves_both_kinds_of_end_running_test() -> Nil {
  assert_end_rolls_back(
    storage.Defect("could not record the end"),
    sessions.StoreDefect("could not record the end"),
  )
}

fn assert_end_rolls_back(
  failure: storage.Failure,
  expected: sessions.Refusal,
) -> Nil {
  use turns, messages, told <- with_listener(Error(failure))
  let session = support.fresh("s")
  let turn = support.claimed_turn(turns, messages, session, "answer me")
  assert complete(turns, turn) == Error(expected)
  assert told() == Some(#(session, turn, sessions.EndedDone))
  assert support.state(turns, session) == sessions.Running
  assert sessions.fail_turn(
      turns,
      turn_id: turn,
      claim_number: 1,
      code: "broken",
    )
    == Error(expected)
  assert told() == Some(#(session, turn, sessions.EndedFailed))
  assert support.state(turns, session) == sessions.Running
}
