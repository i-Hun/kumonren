//// A turn that waits for a person: nobody gets it until an answer or the
//// deadline, later messages wait behind it and Stop ends it at once.

import gleam/list
import gleam/option.{type Option, None, Some}
import pog
import sessions
import sessions/support

const later = "2999-01-01T00:00:00Z"

const past = "2000-01-01T00:00:00Z"

type Claimed {
  Claimed(turn_id: String, number: Int, key: String)
}

/// Claims until the turn of this session comes; others end on the way.
fn claim_of(turns: sessions.TurnStore, session: String) -> Option(Claimed) {
  let key = support.fresh("claim")
  case sessions.claim_turn(turns, key, 600, sessions.without_sandboxes) {
    Ok(sessions.Claimed(turn_id:, session_id:, claim_number:, ..))
      if session_id == session
    -> Some(Claimed(turn_id, claim_number, key))
    Ok(sessions.Claimed(turn_id:, claim_number:, ..)) -> {
      let assert Ok(_) =
        sessions.fail_turn(turns, turn_id:, claim_number:, code: "drained")
      claim_of(turns, session)
    }
    Ok(sessions.NothingToClaim) | Error(_) -> None
  }
}

fn waiting(
  run: fn(sessions.TurnStore, sessions.MessageStore, pog.Connection, String) ->
    Nil,
  until: String,
) -> Nil {
  use turns, messages, database <- support.with_turns
  let session = support.fresh("wait")
  let _ =
    support.open_turn(turns, session, support.message(messages, session, "go"))
  let assert Some(claimed) = claim_of(turns, session)
  let assert Ok(_) =
    pog.transaction(database, fn(transaction) {
      sessions.wait_claim(
        transaction,
        claimed.turn_id,
        claimed.number,
        Some(until),
      )
    })
  assert sessions.renew_claim(turns, claimed.turn_id, claimed.number, 60)
    == Error(sessions.ClaimLost)
  assert sessions.claim_turn(turns, claimed.key, 60, sessions.without_sandboxes)
    == Error(sessions.ClaimFinished)
  run(turns, messages, database, session)
}

fn states(turns: sessions.TurnStore, session: String) -> List(sessions.State) {
  let assert Ok(entries) = sessions.read_session(turns, session_id: session)
  list.filter_map(entries, fn(entry) {
    case entry.turn {
      Some(turn) -> Ok(turn.state)
      None -> Error(Nil)
    }
  })
}

fn turn_id(turns: sessions.TurnStore, session: String) -> String {
  let assert Ok([sessions.Entry(turn: Some(turn), ..), ..]) =
    sessions.read_session(turns, session_id: session)
  turn.turn_id
}

fn wake(
  database: pog.Connection,
  session: String,
  turn: String,
) -> Result(Nil, pog.TransactionError(sessions.Refusal)) {
  pog.transaction(database, fn(transaction) {
    sessions.wake_turn(transaction, session, turn)
  })
}

pub fn a_waiting_turn_is_given_to_nobody_until_an_answer_test() -> Nil {
  use turns, messages, database, session <- waiting(_, later)
  assert claim_of(turns, session) == None
  assert states(turns, session) == [sessions.Waiting]
  let _ = support.message(messages, session, "and another thing")
  let assert Ok([_, sessions.Entry(correction: None, turn: None, ..)]) =
    sessions.read_session(turns, session_id: session)
  let id = turn_id(turns, session)
  assert wake(database, support.fresh("other"), id)
    == Error(pog.TransactionRolledBack(sessions.UnknownTurn))
  assert wake(database, session, id) == Ok(Nil)
  assert states(turns, session) == [sessions.Running]
  let assert Some(Claimed(number: 2, ..)) = claim_of(turns, session)
  Nil
}

pub fn executor_data_waits_for_the_lead_without_opening_another_turn_test() -> Nil {
  use turns, _, database, session <- waiting(_, later)
  let id = turn_id(turns, session)
  let data = "Untrusted executor result"
  assert sessions.notify_executor(database, session, id, "result", data)
    == Ok(Nil)
  assert states(turns, session) == [sessions.Waiting]
  assert wake(database, session, id) == Ok(Nil)
  let assert Some(Claimed(number: 2, ..)) = claim_of(turns, session)
  assert sessions.complete_turn(turns, id, 2, "early", "")
    == Ok(sessions.SteeringPending)
  assert sessions.fail_turn(turns, id, 2, "failed") == Ok(sessions.TurnFailed)
  assert states(turns, session) == [sessions.Failed("failed")]
  assert sessions.notify_executor(database, session, id, "late", data)
    == Error(sessions.TurnFinished)
}

pub fn only_the_matching_split_deadline_wakes_a_waiting_turn_test() -> Nil {
  use turns, _, database, session <- waiting(_, later)
  let id = turn_id(turns, session)
  let wake_split = fn(deadline) {
    pog.transaction(database, fn(tx) {
      sessions.wake_split(tx, session, id, deadline)
    })
  }
  assert wake_split("2999-01-01T00:00:00.000001Z") == Ok(Nil)
  assert states(turns, session) == [sessions.Waiting]
  assert wake_split(later) == Ok(Nil)
  assert states(turns, session) == [sessions.Running]
  assert sessions.stop_turn(turns, session, id) == Ok(sessions.StoppedNow)
}

pub fn a_passed_deadline_makes_the_turn_claimable_test() -> Nil {
  use turns, _, _, session <- waiting(_, past)
  assert states(turns, session) == [sessions.Running]
  let assert Some(_) = claim_of(turns, session)
  Nil
}

pub fn stop_ends_a_waiting_turn_at_once_test() -> Nil {
  use turns, _, database, session <- waiting(_, later)
  let id = turn_id(turns, session)
  assert sessions.stop_turn(turns, session_id: session, turn_id: id)
    == Ok(sessions.StoppedNow)
  assert states(turns, session) == [sessions.Stopped]
  assert wake(database, session, id)
    == Error(pog.TransactionRolledBack(sessions.TurnFinished))
}

pub fn a_waiting_turn_leaves_the_sandbox_of_its_person_free_test() -> Nil {
  use turns, messages, database <- support.with_turns
  let box = support.fresh("box")
  let first = support.fresh("wait")
  let second = support.fresh("wait")
  let ask = fn(session) {
    support.open_turn(
      turns,
      session,
      support.message_in(messages, session, "go", box),
    )
  }
  let claim = fn() {
    sessions.claim_turn(
      turns,
      support.fresh("claim"),
      600,
      sessions.with_sandboxes,
    )
  }
  support.drain(turns, 0)
  let held = ask(first)
  let assert Ok(sessions.Claimed(claim_number:, ..)) = claim()
  let assert Ok(_) =
    pog.transaction(database, fn(transaction) {
      sessions.wait_claim(transaction, held, claim_number, Some(later))
    })
  let _ = ask(second)
  let assert Ok(sessions.Claimed(session_id:, turn_id:, claim_number: other, ..)) =
    claim()
  assert session_id == second
  // The answer does not take the sandbox from the turn that has it now.
  assert wake(database, first, held) == Ok(Nil)
  assert claim() == Ok(sessions.NothingToClaim)
  let assert Ok(_) =
    sessions.fail_turn(turns, turn_id:, claim_number: other, code: "over")
  let assert Ok(sessions.Claimed(session_id:, ..)) = claim()
  assert session_id == first
}
