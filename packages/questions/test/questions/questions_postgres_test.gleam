import audit
import gleam/dict
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{None, Some}
import pog
import questions
import questions/database
import storage

pub fn a_call_asks_once_and_keeps_its_deadline_test() -> Nil {
  use conn <- database.with_db
  let turn = database.fresh("turn")
  let first = database.asked(conn, turn)
  assert first.state == questions.Open
  assert questions.open(conn, turn) == Ok(Some(first))
  let later = questions.Draft(..database.draft(), wait_seconds: 6000)
  assert questions.ask(conn, turn_id: turn, call_id: "c1", draft: later)
    == Ok(first)
  assert database.kinds(conn, turn) == ["question.asked"]
}

pub fn a_call_cannot_ask_something_else_test() -> Nil {
  use conn <- database.with_db
  let turn = database.fresh("turn")
  let first = database.asked(conn, turn)
  let other = questions.Draft(..database.draft(), fallback: "December")
  assert questions.ask(conn, turn_id: turn, call_id: "c1", draft: other)
    == Error(questions.CallReused)
  assert questions.open(conn, turn) == Ok(Some(first))
}

pub fn a_question_without_a_choice_is_not_stored_test() -> Nil {
  use conn <- database.with_db
  let turn = database.fresh("turn")
  let draft = questions.Draft(..database.draft(), options: ["November"])
  let assert Error(questions.Invalid(_)) =
    questions.ask(conn, turn_id: turn, call_id: "c1", draft:)
  assert questions.open(conn, turn) == Ok(None)
}

pub fn the_first_answer_counts_test() -> Nil {
  use conn <- database.with_db
  let turn = database.fresh("turn")
  let question = database.asked(conn, turn)
  assert database.answer(conn, question, "January") == Ok(questions.Stored)
  assert database.answer(conn, question, "January") == Ok(questions.Repeated)
  assert database.answer(conn, question, "December")
    == Error(questions.AlreadyAnswered)
  assert questions.open(conn, turn) == Ok(None)
  assert database.asked(conn, turn).state == questions.Answered("January")
  // The answer stays after the deadline.
  database.expire(conn, question)
  assert database.asked(conn, turn).state == questions.Answered("January")
  assert database.kinds(conn, turn) == ["question.asked", "question.answered"]
}

pub fn the_journal_names_the_person_and_no_text_test() -> Nil {
  use conn <- database.with_db
  let turn = database.fresh("turn")
  let question = database.asked(conn, turn)
  let assert Ok(_) = database.answer(conn, question, "January")
  let assert [asked, answered] = database.events(conn, turn)
  let id = #("question_id", audit.Code(question.id))
  assert asked.facts == dict.from_list([id])
  assert answered.facts == dict.from_list([id, #("person", audit.Code("ann"))])
}

pub fn a_deadline_without_an_answer_is_final_test() -> Nil {
  use conn <- database.with_db
  let turn = database.fresh("turn")
  let question = database.asked(conn, turn)
  database.expire(conn, question)
  assert questions.open(conn, turn) == Ok(None)
  assert database.answer(conn, question, "December") == Error(questions.Expired)
  assert database.asked(conn, turn).state == questions.Lapsed
  assert database.asked(conn, turn).state == questions.Lapsed
  assert database.kinds(conn, turn) == ["question.asked", "question.lapsed"]
}

pub fn only_a_question_that_the_turn_heard_as_lapsed_is_listed_test() -> Nil {
  use conn <- database.with_db
  let turn = database.fresh("turn")
  let question = database.asked(conn, turn)
  database.expire(conn, question)
  // The turn has not asked again yet, so it did not go on with the default.
  assert questions.lapsed(conn, [turn]) == Ok([])
  assert database.asked(conn, turn).state == questions.Lapsed
  let other = database.fresh("turn")
  let second = database.asked(conn, other)
  database.expire(conn, second)
  let _ = database.asked(conn, other)
  assert questions.lapsed(conn, [other, turn])
    == Ok([
      #(turn, questions.Lapse(question.text, question.fallback)),
      #(other, questions.Lapse(second.text, second.fallback)),
    ])
}

pub fn an_answer_names_its_turn_and_question_test() -> Nil {
  use conn <- database.with_db
  let turn = database.fresh("turn")
  let question = database.asked(conn, turn)
  let foreign = questions.Question(..question, turn_id: database.fresh("turn"))
  assert database.answer(conn, foreign, "December")
    == Error(questions.UnknownQuestion)
  let missing = questions.Question(..question, id: "ask:none")
  assert database.answer(conn, missing, "December")
    == Error(questions.UnknownQuestion)
  assert questions.find(conn, "ask:none") == Ok(None)
  assert questions.open(conn, turn) == Ok(Some(question))
}

/// Another process answers and commits half a second later. Gives what will tell
/// how it ended.
fn answering(
  conn: pog.Connection,
  question: questions.Question,
) -> Subject(Result(questions.Outcome, questions.Refusal)) {
  let answered: Subject(Nil) = process.new_subject()
  let done = process.new_subject()
  process.spawn(fn() {
    let outcome = {
      use transaction <- storage.transaction(conn, questions.NotStored)
      let stored =
        questions.answer(
          transaction,
          id: question.id,
          turn_id: question.turn_id,
          person: "ann",
          text: "December",
        )
      process.send(answered, Nil)
      process.sleep(500)
      stored
    }
    process.send(done, outcome)
  })
  let assert Ok(Nil) = process.receive(answered, within: 5000)
  done
}

/// The turn hears one thing for good: whoever takes the row first decides.
pub fn a_repeated_call_waits_for_an_answer_test() -> Nil {
  use conn <- database.with_db
  let turn = database.fresh("turn")
  let done = answering(conn, database.asked(conn, turn))
  assert database.asked(conn, turn).state == questions.Answered("December")
  assert process.receive(done, within: 5000) == Ok(Ok(questions.Stored))
}

pub fn an_answer_waits_for_another_one_test() -> Nil {
  use conn <- database.with_db
  let question = database.asked(conn, database.fresh("turn"))
  let done = answering(conn, question)
  assert database.answer(conn, question, "January")
    == Error(questions.AlreadyAnswered)
  assert process.receive(done, within: 5000) == Ok(Ok(questions.Stored))
}

pub fn equal_calls_at_the_same_time_ask_one_question_test() -> Nil {
  use conn <- database.with_db
  let turn = database.fresh("turn")
  let inbox: Subject(questions.Question) = process.new_subject()
  list.each([1, 2, 3, 4], fn(_) {
    process.spawn(fn() { process.send(inbox, database.asked(conn, turn)) })
  })
  let found =
    list.map([1, 2, 3, 4], fn(_) {
      let assert Ok(question) = process.receive(inbox, within: 5000)
      question
    })
  assert list.length(list.unique(found)) == 1
  assert database.kinds(conn, turn) == ["question.asked"]
}
