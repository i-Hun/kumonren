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

pub fn a_turn_does_not_end_when_it_cannot_be_told_test() -> Nil {
  use turns, messages, _told <- with_listener(Error(storage.Unavailable))
  let session = support.fresh("s")
  let turn = support.claimed_turn(turns, messages, session, "answer me")
  assert complete(turns, turn) == Error(sessions.TryAgain)
  assert support.state(turns, session) == sessions.Running
}
