//// One question to the journal for all streams, without a database.

import audit
import gleam/erlang/process.{type Name, type Pid, type Subject}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/turn_events/watcher.{News, Watched}
import storage

type Question {
  Question(
    turns: List(String),
    reply: Subject(Result(List(audit.Position), storage.Failure)),
  )
}

fn start() -> #(Name(watcher.Message), Pid, Subject(Question)) {
  let name = process.new_name("test_watcher")
  let questions = process.new_subject()
  let find = fn(turns) {
    process.call_forever(questions, Question(
      list.sort(turns, string.compare),
      _,
    ))
  }
  let assert Ok(started) = watcher.start(name, find, period_ms: 20)
  #(name, started.pid, questions)
}

/// A stream that passes on what it hears.
fn stream(
  name: Name(watcher.Message),
  turn_id: String,
  after: Int,
) -> #(Pid, Subject(watcher.Signal)) {
  let heard = process.new_subject()
  let pid = process.spawn_unlinked(process.sleep_forever)
  watcher.watch(
    name,
    watcher.Reader(stream: pid, turn_id:, after:, hear: process.send(heard, _)),
  )
  assert process.receive(heard, 1000) == Ok(Watched)
  #(pid, heard)
}

fn asked(questions: Subject(Question)) -> Question {
  let assert Ok(question) = process.receive(questions, 1000)
  question
}

/// The question that names these turns. One may be on its way already.
fn asked_for(questions: Subject(Question), turns: List(String)) -> Question {
  let question = asked(questions)
  case question.turns == turns {
    True -> question
    False -> {
      process.send(question.reply, Error(storage.Unavailable))
      asked_for(questions, turns)
    }
  }
}

pub fn one_question_wakes_only_the_streams_with_news_test() -> Nil {
  let #(name, _, questions) = start()
  let #(_, first) = stream(name, "a", 3)
  // An event came before the registration: the position tells.
  let #(_, second) = stream(name, "a", 2)
  let #(_, quiet) = stream(name, "b", 1)
  let #(_, ended) = stream(name, "c", 5)
  let #(_, gone) = stream(name, "d", 1)
  let question = asked_for(questions, ["a", "b", "c", "d"])
  // Never two questions at once.
  assert process.receive(questions, 100) == Error(Nil)
  process.send(
    question.reply,
    Ok([
      audit.position("a", 3, None),
      audit.position("b", 1, None),
      audit.position("c", 5, Some(5)),
    ]),
  )
  assert process.receive(second, 1000) == Ok(News)
  assert process.receive(ended, 1000) == Ok(News)
  assert process.receive(gone, 1000) == Ok(News)
  // Who was woken is asked for again only after a new registration.
  let question = asked_for(questions, ["a", "b"])
  assert process.receive(first, 0) == Error(Nil)
  process.send(
    question.reply,
    Ok([audit.position("a", 4, None), audit.position("b", 1, None)]),
  )
  assert process.receive(first, 1000) == Ok(News)
  assert process.receive(quiet, 50) == Error(Nil)
}

pub fn a_stream_that_registers_during_a_question_is_not_forgotten_test() -> Nil {
  let #(name, _, questions) = start()
  let #(_, _) = stream(name, "a", 1)
  let question = asked_for(questions, ["a"])
  let #(_, late) = stream(name, "b", 1)
  process.send(question.reply, Ok([audit.position("a", 1, None)]))
  let question = asked_for(questions, ["a", "b"])
  assert process.receive(late, 0) == Error(Nil)
  process.send(question.reply, Ok([audit.position("b", 2, None)]))
  assert process.receive(late, 1000) == Ok(News)
}

pub fn an_ended_stream_is_forgotten_test() -> Nil {
  let #(name, _, questions) = start()
  let #(pid, _) = stream(name, "a", 1)
  let #(_, _) = stream(name, "b", 1)
  let question = asked_for(questions, ["a", "b"])
  process.kill(pid)
  process.sleep(50)
  process.send(question.reply, Error(storage.Unavailable))
  assert asked(questions).turns == ["b"]
}

pub fn without_streams_nobody_asks_test() -> Nil {
  let #(_, _, questions) = start()
  assert process.receive(questions, 150) == Error(Nil)
}

pub fn a_failed_question_is_asked_again_test() -> Nil {
  let #(name, _, questions) = start()
  let #(_, heard) = stream(name, "a", 1)
  process.send(asked_for(questions, ["a"]).reply, Error(storage.Unavailable))
  let question = asked(questions)
  assert process.receive(heard, 0) == Error(Nil)
  // The driver may crash too. That ends only the process that asked.
  let assert Ok(asker) = process.subject_owner(question.reply)
  process.kill(asker)
  let question = asked(questions)
  process.send(question.reply, Ok([audit.position("a", 2, None)]))
  assert process.receive(heard, 1000) == Ok(News)
}

/// Asking again would not help, so each stream reads and sees the defect.
pub fn a_defect_leaves_no_stream_asleep_test() -> Nil {
  let #(name, _, questions) = start()
  let #(_, heard) = stream(name, "a", 1)
  process.send(
    asked_for(questions, ["a"]).reply,
    Error(storage.Defect("no table")),
  )
  assert process.receive(heard, 1000) == Ok(News)
}

pub fn a_missing_watcher_is_not_heard_test() -> Nil {
  let heard = process.new_subject()
  watcher.watch(
    process.new_name("nobody"),
    watcher.Reader(process.self(), "a", 1, process.send(heard, _)),
  )
  assert process.receive(heard, 50) == Error(Nil)
}
