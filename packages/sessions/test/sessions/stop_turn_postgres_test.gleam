//// Stop of a turn on a real PostgreSQL.

import gleam/list
import pog
import sessions
import sessions/forced_end/sql as forced_end
import sessions/support

const opened = "turn.opened"

const claimed = "turn.claimed"

const asked = "turn.stop_requested"

const stopped = "turn.stopped"

fn kinds(database: pog.Connection, turn_id: String) -> List(String) {
  support.kinds(support.events(database, turn_id))
}

/// Who ended the turn, by its last event.
fn stopped_by(
  database: pog.Connection,
  turn_id: String,
) -> Result(String, support.NoFact) {
  let assert Ok(event) = list.last(support.events(database, turn_id))
  assert event.event.kind == stopped
  support.code_fact(event, "by")
}

fn complete(
  turns: sessions.TurnStore,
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

fn fail(
  turns: sessions.TurnStore,
  turn_id: String,
) -> Result(sessions.Failed, sessions.Refusal) {
  sessions.fail_turn(turns, turn_id:, claim_number: 1, code: "engine_crashed")
}

fn renew(
  turns: sessions.TurnStore,
  turn_id: String,
) -> Result(Nil, sessions.Refusal) {
  sessions.renew_claim(turns, turn_id:, claim_number: 1, lease_seconds: 60)
}

pub fn a_waiting_turn_stops_at_once_and_is_never_claimed_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let session_id = support.fresh("session")
  let sequence = support.message(messages, session_id, "the question")
  let turn_id = support.open_turn(turns, session_id, sequence)
  let stop = fn() { sessions.stop_turn(turns, session_id:, turn_id:) }
  assert stop() == Ok(sessions.StoppedNow)
  assert stop() == Ok(sessions.StoppedNow)
  assert support.state(turns, session_id) == sessions.Stopped
  assert sessions.claim_turn(
      turns,
      claim_key: support.fresh("worker"),
      lease_seconds: 60,
      sandboxes: sessions.without_sandboxes,
    )
    == Ok(sessions.NothingToClaim)
  assert kinds(database, turn_id) == [opened, stopped]
  assert stopped_by(database, turn_id) == Ok("user")
}

pub fn a_held_turn_stops_when_its_engine_confirms_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let session_id = support.fresh("session")
  let sequence = support.message(messages, session_id, "the question")
  let turn_id = support.open_turn(turns, session_id, sequence)
  let key = support.fresh("worker")
  let claim = fn() {
    sessions.claim_turn(turns, key, 60, sessions.without_sandboxes)
  }
  let assert Ok(sessions.Claimed(claim_number: 1, ..)) = claim()
  let stop = fn() { sessions.stop_turn(turns, session_id:, turn_id:) }
  assert stop() == Ok(sessions.StopAsked)
  assert stop() == Ok(sessions.StopAsked)
  assert support.state(turns, session_id) == sessions.Stopping
  assert complete(turns, turn_id) == Error(sessions.TurnStopped)
  assert fail(turns, turn_id) == Error(sessions.TurnStopped)
  assert renew(turns, turn_id) == Error(sessions.TurnStopped)
  assert claim() == Error(sessions.ClaimFinished)
  assert kinds(database, turn_id) == [opened, claimed, asked]

  let confirm = fn() { sessions.confirm_stop(turns, turn_id:, claim_number: 1) }
  assert confirm() == Ok(sessions.StopConfirmed)
  assert confirm() == Ok(sessions.StopConfirmedBefore)
  assert stop() == Ok(sessions.StoppedNow)
  assert complete(turns, turn_id) == Error(sessions.TurnStopped)
  assert claim() == Error(sessions.ClaimFinished)
  assert support.state(turns, session_id) == sessions.Stopped
  assert kinds(database, turn_id) == [opened, claimed, asked, stopped]
  assert stopped_by(database, turn_id) == Ok("engine")
}

pub fn stop_after_the_end_keeps_the_answer_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let session_id = support.fresh("session")
  let turn_id = support.claimed_turn(turns, messages, session_id, "why?")
  assert complete(turns, turn_id) == Ok(sessions.Completed)
  assert sessions.stop_turn(turns, session_id:, turn_id:)
    == Error(sessions.TurnFinished)
  assert support.state(turns, session_id)
    == sessions.Done(answer: "the answer", private_draft: "")
  assert kinds(database, turn_id) == [opened, claimed, "turn.done"]
}

pub fn an_expired_turn_stops_at_once_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let session_id = support.fresh("session")
  let turn_id = support.claimed_briefly(turns, messages, session_id)
  support.wait_for_the_end_of_a_short_lease()
  assert sessions.stop_turn(turns, session_id:, turn_id:)
    == Ok(sessions.StoppedNow)
  assert kinds(database, turn_id) == [opened, claimed, stopped]
  assert stopped_by(database, turn_id) == Ok("user")
  assert complete(turns, turn_id) == Error(sessions.TurnStopped)
}

pub fn a_second_stop_ends_the_turn_of_a_silent_engine_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let session_id = support.fresh("session")
  let turn_id = support.claimed_briefly(turns, messages, session_id)
  let stop = fn() { sessions.stop_turn(turns, session_id:, turn_id:) }
  assert stop() == Ok(sessions.StopAsked)
  support.wait_for_the_end_of_a_short_lease()
  assert stop() == Ok(sessions.StoppedNow)
  assert kinds(database, turn_id) == [opened, claimed, asked, stopped]
}

pub fn a_turn_of_another_session_is_unknown_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let session_id = support.fresh("session")
  let turn_id = support.claimed_turn(turns, messages, session_id, "why?")
  let other = support.fresh("session")
  let _ = support.message(messages, other, "another question")
  let stop = fn(session_id, turn_id) {
    sessions.stop_turn(turns, session_id:, turn_id:)
  }
  assert stop(other, turn_id) == Error(sessions.UnknownTurn)
  assert stop(session_id, support.fresh("turn")) == Error(sessions.UnknownTurn)
  assert support.state(turns, session_id) == sessions.Running
  assert kinds(database, turn_id) == [opened, claimed]
}

/// Without the decisions: a defect in the code cannot store an answer either.
pub fn the_table_refuses_another_end_after_stop_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let session_id = support.fresh("session")
  let turn_id = support.claimed_turn(turns, messages, session_id, "why?")
  let refused_by = fn(state) {
    let assert Error(pog.ConstraintViolated(constraint:, ..)) =
      forced_end.force_end(database, turn_id, state)
    constraint
  }
  assert refused_by("stopped") == "stopped_turn_was_asked"
  assert sessions.stop_turn(turns, session_id:, turn_id:)
    == Ok(sessions.StopAsked)
  assert refused_by("done") == "asked_turn_only_stops"
  assert refused_by("failed") == "asked_turn_only_stops"
  let assert Ok(_) = sessions.confirm_stop(turns, turn_id:, claim_number: 1)
  assert refused_by("done") == "asked_turn_only_stops"
  assert refused_by("failed") == "asked_turn_only_stops"
}

type Race {
  Answer(Result(sessions.Completed, sessions.Refusal))
  Stop(Result(sessions.StopOutcome, sessions.Refusal))
}

pub fn an_answer_and_a_stop_never_both_win_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  use _ <- list.each(list.repeat(Nil, 40))
  let session_id = support.fresh("session")
  let turn_id = support.claimed_turn(turns, messages, session_id, "why?")
  let stop = fn() { Stop(sessions.stop_turn(turns, session_id:, turn_id:)) }
  let results =
    support.at_once([
      stop,
      fn() { Answer(complete(turns, turn_id)) },
      stop,
      stop,
    ])
  let all_are = fn(answer, stop) {
    list.all(results, fn(result) {
      result == Answer(answer) || result == Stop(stop)
    })
  }
  case support.state(turns, session_id) {
    sessions.Done(answer: "the answer", ..) -> {
      assert all_are(Ok(sessions.Completed), Error(sessions.TurnFinished))
      assert kinds(database, turn_id) == [opened, claimed, "turn.done"]
    }
    sessions.Stopping -> {
      assert all_are(Error(sessions.TurnStopped), Ok(sessions.StopAsked))
      let assert Ok(sessions.StopConfirmed) =
        sessions.confirm_stop(turns, turn_id:, claim_number: 1)
      assert kinds(database, turn_id) == [opened, claimed, asked, stopped]
    }
    sessions.Running
    | sessions.Waiting
    | sessions.Stopped
    | sessions.Done(..)
    | sessions.Failed(_) -> panic as "neither the answer nor the stop won"
  }
}
