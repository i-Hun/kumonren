//// Answers and failures of turns on a real PostgreSQL.

import audit
import gleam/dict
import gleam/list
import gleam/option.{Some}
import gleam/string
import sessions
import sessions/support
import storage

fn count(results: List(Result(a, b)), value: Result(a, b)) -> Int {
  list.count(results, fn(result) { result == value })
}

pub type Race {
  Answer(Result(sessions.Completed, sessions.Refusal))
  Failure(Result(sessions.Failed, sessions.Refusal))
}

pub fn concurrent_completions_store_one_answer_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let session_id = support.fresh("session")
  let turn_id =
    support.claimed_turn(turns, messages, session_id, "the question")
  let job = fn() {
    sessions.complete_turn(
      turns,
      turn_id:,
      claim_number: 1,
      answer: "same answer",
      private_draft: "same draft",
    )
  }
  let results = support.at_once(list.repeat(job, 20))
  assert count(results, Ok(sessions.Completed)) == 1
  assert count(results, Ok(sessions.CompletedBefore)) == 19
  let done_events =
    support.events(database, turn_id)
    |> list.count(fn(event) { event.event.kind == "turn.done" })
  assert done_events == 1
}

pub fn different_answers_at_once_leave_one_answer_test() -> Nil {
  use turns, messages, _ <- support.with_turns
  support.drain(turns, 1)
  let session_id = support.fresh("session")
  let turn_id =
    support.claimed_turn(turns, messages, session_id, "the question")
  let answers = support.ids("answer", 20)
  let jobs =
    list.map(answers, fn(answer) {
      fn() {
        sessions.complete_turn(
          turns,
          turn_id:,
          claim_number: 1,
          answer:,
          private_draft: "draft",
        )
      }
    })
  let results = support.at_once(jobs)
  assert count(results, Ok(sessions.Completed)) == 1
  assert count(results, Error(sessions.TurnFinished)) == 19
  let assert Ok([entry]) = sessions.read_session(turns, session_id:)
  let assert Some(sessions.Turn(state: sessions.Done(answer:, ..), ..)) =
    entry.turn
  assert list.contains(answers, answer)
}

pub fn complete_and_fail_at_once_agree_test() -> Nil {
  use turns, messages, _ <- support.with_turns
  support.drain(turns, 1)
  let session_id = support.fresh("session")
  let turn_id =
    support.claimed_turn(turns, messages, session_id, "the question")
  let results =
    support.at_once([
      fn() {
        Answer(sessions.complete_turn(
          turns,
          turn_id:,
          claim_number: 1,
          answer: "the answer",
          private_draft: "the draft",
        ))
      },
      fn() {
        Failure(sessions.fail_turn(
          turns,
          turn_id:,
          claim_number: 1,
          code: "engine_crashed",
        ))
      },
    ])
  let completions =
    list.count(results, fn(result) { result == Answer(Ok(sessions.Completed)) })
  let failures =
    list.count(results, fn(result) {
      result == Failure(Ok(sessions.TurnFailed))
    })
  assert completions + failures == 1
  let assert Ok([entry]) = sessions.read_session(turns, session_id:)
  let assert Some(sessions.Turn(state: state, ..)) = entry.turn
  assert case state {
    sessions.Done(answer: "the answer", private_draft: "the draft") ->
      completions == 1
    sessions.Failed(code: "engine_crashed") -> failures == 1
    sessions.Running
    | sessions.Waiting
    | sessions.Stopping
    | sessions.Stopped
    | sessions.Done(..)
    | sessions.Failed(_) -> False
  }
}

pub fn complete_refusals_test() -> Nil {
  use turns, messages, _ <- support.with_turns
  support.drain(turns, 1)
  let session_id = support.fresh("session")
  let sequence = support.message(messages, session_id, "a question")
  let turn_id = support.open_turn(turns, session_id, sequence)
  assert sessions.complete_turn(
      turns,
      turn_id:,
      claim_number: 1,
      answer: "too early",
      private_draft: "",
    )
    == Error(sessions.NotClaimed)
  assert sessions.complete_turn(
      turns,
      turn_id: support.fresh("turn"),
      claim_number: 1,
      answer: "unknown",
      private_draft: "",
    )
    == Error(sessions.UnknownTurn)
  let assert Ok(sessions.Claimed(turn_id: failed_id, ..)) =
    sessions.claim_turn(
      turns,
      claim_key: support.fresh("worker"),
      lease_seconds: 60,
      sandboxes: sessions.without_sandboxes,
    )
  assert failed_id == turn_id
  assert sessions.fail_turn(
      turns,
      turn_id: failed_id,
      claim_number: 1,
      code: "engine_crashed",
    )
    == Ok(sessions.TurnFailed)
  assert sessions.complete_turn(
      turns,
      turn_id: failed_id,
      claim_number: 1,
      answer: "late",
      private_draft: "",
    )
    == Error(sessions.TurnFinished)
}

pub fn fail_refusals_test() -> Nil {
  use turns, messages, _ <- support.with_turns
  support.drain(turns, 1)
  let session_id = support.fresh("session")
  let done_id = support.claimed_turn(turns, messages, session_id, "done turn")
  assert sessions.complete_turn(
      turns,
      turn_id: done_id,
      claim_number: 1,
      answer: "the answer",
      private_draft: "",
    )
    == Ok(sessions.Completed)
  assert sessions.fail_turn(
      turns,
      turn_id: done_id,
      claim_number: 1,
      code: "engine_crashed",
    )
    == Error(sessions.TurnFinished)
  let failed_id =
    support.claimed_turn(turns, messages, session_id, "fail twice")
  assert sessions.fail_turn(
      turns,
      turn_id: failed_id,
      claim_number: 1,
      code: "engine_crashed",
    )
    == Ok(sessions.TurnFailed)
  assert sessions.fail_turn(
      turns,
      turn_id: failed_id,
      claim_number: 1,
      code: "engine_crashed",
    )
    == Ok(sessions.TurnFailedBefore)
  assert sessions.fail_turn(
      turns,
      turn_id: failed_id,
      claim_number: 1,
      code: "engine_timeout",
    )
    == Error(sessions.TurnFinished)
  assert sessions.fail_turn(
      turns,
      turn_id: support.fresh("turn"),
      claim_number: 1,
      code: "x",
    )
    == Error(sessions.UnknownTurn)
  let sequence = support.message(messages, session_id, "never claimed")
  let waiting_id = support.open_turn(turns, session_id, sequence)
  assert sessions.fail_turn(
      turns,
      turn_id: waiting_id,
      claim_number: 1,
      code: "x",
    )
    == Error(sessions.NotClaimed)
}

pub fn read_turn_refuses_invalid_and_unknown_ids_test() -> Nil {
  use _, _, database <- support.with_turns
  assert sessions.read_turn(database, turn_id: "bad/id")
    == Error(sessions.InvalidTurnId)
  assert sessions.read_turn(database, turn_id: support.fresh("missing"))
    == Error(sessions.UnknownTurn)
}

pub fn multiline_draft_answer_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let session_id = support.fresh("session")
  let turn_id =
    support.claimed_turn(turns, messages, session_id, "the question")
  assert sessions.read_turn(database, turn_id:) == Ok(sessions.Running)
  let answer = "line one\nline \"two\" and 'three' with \\ slash"
  let draft = "draft\n\"quoted\" 'single' \\ end"
  assert sessions.complete_turn(
      turns,
      turn_id:,
      claim_number: 1,
      answer:,
      private_draft: draft,
    )
    == Ok(sessions.Completed)
  let assert Ok([entry]) = sessions.read_session(turns, session_id:)
  let assert Some(sessions.Turn(
    state: sessions.Done(answer: stored_answer, private_draft: stored_draft),
    ..,
  )) = entry.turn
  assert stored_answer == answer
  assert stored_draft == draft
  let events = support.events(database, turn_id)
  assert sessions.read_turn(database, turn_id:)
    == Ok(sessions.Done(answer, draft))
  assert support.events(database, turn_id) == events
}

pub fn audit_has_no_content_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let session_id = support.fresh("session")
  let question = "question-marker-xyz"
  let answer = "ответ-marker-xyz"
  let draft = "черновик-marker-xyz"
  let turn_id = support.claimed_turn(turns, messages, session_id, question)
  assert sessions.complete_turn(
      turns,
      turn_id:,
      claim_number: 1,
      answer:,
      private_draft: draft,
    )
    == Ok(sessions.Completed)
  let events = support.events(database, turn_id)
  assert support.kinds(events) == ["turn.opened", "turn.claimed", "turn.done"]
  let hides = fn(event: audit.Recorded) {
    dict.values(event.event.facts)
    |> list.all(fn(fact) {
      case fact {
        audit.Code(value) ->
          !string.contains(value, question)
          && !string.contains(value, answer)
          && !string.contains(value, draft)
        audit.Number(_) -> True
      }
    })
  }
  assert list.all(events, hides)
  let assert [_, _, done_event] = events
  let assert [_, claimed_event, _] = events
  assert support.number_fact(claimed_event, "claim_number") == Ok(1)
  // Computed outside Gleam, so the test does not repeat the code.
  assert support.code_fact(done_event, "answer_sha256")
    == Ok("9494fdbe8edaf888c9edffe21c2a723d0d12f59c2e8c59a269fe939a704e3a68")
  assert support.number_fact(done_event, "answer_bytes") == Ok(21)
  assert support.code_fact(done_event, "draft_sha256")
    == Ok("30548a1605c7e6a287e7bf6e1e11e3874d7a725894713e716a95baef3f15719f")
  assert support.number_fact(done_event, "draft_bytes") == Ok(27)
}

pub fn fresh_agent_second_trial_test() -> Nil {
  use turns, messages, _ <- support.with_turns
  support.drain(turns, 1)
  let session_id = support.fresh("session")
  let first_sequence = support.message(messages, session_id, "first question")
  let first_turn = support.open_turn(turns, session_id, first_sequence)
  let assert Ok(sessions.Claimed(turn_id: claimed, ..)) =
    sessions.claim_turn(
      turns,
      claim_key: support.fresh("worker"),
      lease_seconds: 60,
      sandboxes: sessions.without_sandboxes,
    )
  assert claimed == first_turn
  assert sessions.complete_turn(
      turns,
      turn_id: first_turn,
      claim_number: 1,
      answer: "first answer",
      private_draft: "first draft",
    )
    == Ok(sessions.Completed)
  // An earlier test's lease may have run out meanwhile: drain again, so that
  // the turn opened below is the only one waiting.
  support.drain(turns, 1)
  let second_sequence = support.message(messages, session_id, "second question")
  let second_turn = support.open_turn(turns, session_id, second_sequence)
  let assert Ok(sessions.Claimed(turn_id: claimed, question: asked, ..)) =
    sessions.claim_turn(
      turns,
      claim_key: support.fresh("worker"),
      lease_seconds: 60,
      sandboxes: sessions.without_sandboxes,
    )
  assert claimed == second_turn
  assert asked == "second question"
  let assert Ok(entries) = sessions.read_session(turns, session_id:)
  let assert Ok(first) = support.entry_at(entries, first_sequence)
  assert first.text == "first question"
  let assert Some(sessions.Turn(
    state: sessions.Done(answer: "first answer", private_draft: "first draft"),
    ..,
  )) = first.turn
  let assert Ok(second) = support.entry_at(entries, second_sequence)
  assert second.text == "second question"
  let assert Some(sessions.Turn(state: sessions.Running, ..)) = second.turn
  Nil
}

pub fn refused_operation_writes_no_event_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let session_id = support.fresh("session")
  let sequence = support.message(messages, session_id, "the question")
  let turn_id = support.open_turn(turns, session_id, sequence)
  assert sessions.complete_turn(
      turns,
      turn_id:,
      claim_number: 1,
      answer: "too early",
      private_draft: "",
    )
    == Error(sessions.NotClaimed)
  assert support.kinds(support.events(database, turn_id)) == ["turn.opened"]
  assert support.events(database, support.fresh("turn")) == []
}

/// A finished turn ends its journal, so no module can add a step to it.
pub fn a_finished_turn_takes_no_event_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let done = support.claimed_turn(turns, messages, support.fresh("s"), "first")
  assert support.add_event(database, done) == Ok(Nil)
  assert sessions.complete_turn(
      turns,
      turn_id: done,
      claim_number: 1,
      answer: "answer",
      private_draft: "",
    )
    == Ok(sessions.Completed)
  let failed =
    support.claimed_turn(turns, messages, support.fresh("s"), "second")
  assert sessions.fail_turn(
      turns,
      turn_id: failed,
      claim_number: 1,
      code: "engine_stopped",
    )
    == Ok(sessions.TurnFailed)
  let refused = Error(storage.Constraint("turn_has_ended"))
  assert support.add_event(database, done) == refused
  assert support.add_event(database, failed) == refused
}
