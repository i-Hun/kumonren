//// One question to the journal for all streams, without a database.

import audit
import ffi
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
  start_every(20)
}

fn start_every(
  period_ms: Int,
) -> #(Name(watcher.Message), Pid, Subject(Question)) {
  let name = process.new_name("test_watcher")
  let questions = process.new_subject()
  let find = fn(turns) {
    process.call_forever(questions, Question(
      list.sort(turns, string.compare),
      _,
    ))
  }
  let assert Ok(started) = watcher.start(name, find, period_ms:)
  #(name, started.pid, questions)
}

/// A stream that passes on what it hears.
fn stream(
  name: Name(watcher.Message),
  turn_id: String,
  after: Int,
) -> #(Pid, Subject(watcher.Signal)) {
  stream_after_read(name, turn_id, after, ffi.monotonic_ms())
}

fn stream_after_read(
  name: Name(watcher.Message),
  turn_id: String,
  after: Int,
  read_ms: Int,
) -> #(Pid, Subject(watcher.Signal)) {
  let heard = process.new_subject()
  let owner = process.self()
  let pid =
    process.spawn_unlinked(fn() {
      process.new_selector()
      |> process.select_specific_monitor(process.monitor(owner), fn(_) { Nil })
      |> process.selector_receive_forever
    })
  watcher.watch(
    name,
    watcher.Reader(pid, turn_id, after, read_ms, process.send(heard, _)),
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

pub fn a_hint_checks_the_journal_before_the_next_poll_test() -> Nil {
  let #(name, _, questions) = start_every(10_000)
  let #(_, heard) = stream(name, "a", 1)
  watcher.changed(name)
  let question = asked(questions)
  assert question.turns == ["a"]
  assert process.receive(heard, 0) == Error(Nil)
  process.send(question.reply, Ok([audit.position("a", 2, None)]))
  assert process.receive(heard, 1000) == Ok(News)
}

pub fn hints_during_a_read_cause_one_following_read_test() -> Nil {
  let #(name, _, questions) = start_every(10_000)
  let #(_, heard) = stream(name, "a", 1)
  let #(_, quiet) = stream(name, "b", 1)
  watcher.changed(name)
  let first = asked(questions)
  list.each(list.repeat(name, 50), watcher.changed)
  assert process.receive(questions, 100) == Error(Nil)
  process.send(
    first.reply,
    Ok([audit.position("a", 1, None), audit.position("b", 1, None)]),
  )
  let again = asked(questions)
  assert again.turns == ["a", "b"]
  process.send(
    again.reply,
    Ok([audit.position("a", 2, None), audit.position("b", 1, None)]),
  )
  assert process.receive(heard, 1000) == Ok(News)
  assert process.receive(questions, 100) == Error(Nil)
  assert process.receive(quiet, 0) == Error(Nil)
}

pub fn a_hint_before_the_first_registration_is_not_lost_test() -> Nil {
  let #(name, _, questions) = start_every(10_000)
  // The page stopped at 1. The write committed before the stream could wait.
  let read_ms = ffi.monotonic_ms()
  watcher.changed(name)
  assert process.receive(questions, 100) == Error(Nil)
  let #(_, heard) = stream_after_read(name, "a", 1, read_ms)
  let question = asked(questions)
  assert question.turns == ["a"]
  process.send(question.reply, Ok([audit.position("a", 2, None)]))
  assert process.receive(heard, 1000) == Ok(News)
}

pub fn a_hint_can_already_be_checking_another_turn_at_registration_test() -> Nil {
  let #(name, _, questions) = start_every(10_000)
  let #(_, quiet) = stream(name, "a", 1)
  let read_ms = ffi.monotonic_ms()
  watcher.changed(name)
  let first = asked(questions)
  assert first.turns == ["a"]
  let #(_, late) = stream_after_read(name, "b", 1, read_ms)
  process.send(first.reply, Ok([audit.position("a", 1, None)]))
  let again = asked(questions)
  assert again.turns == ["a", "b"]
  process.send(
    again.reply,
    Ok([audit.position("a", 1, None), audit.position("b", 2, None)]),
  )
  assert process.receive(late, 1000) == Ok(News)
  assert process.receive(quiet, 0) == Error(Nil)
}

pub fn a_heartbeat_does_not_recheck_an_old_hint_test() -> Nil {
  let #(name, _, questions) = start_every(10_000)
  let heard = process.new_subject()
  let reader =
    watcher.Reader(process.self(), "a", 1, ffi.monotonic_ms(), process.send(
      heard,
      _,
    ))
  watcher.watch(name, reader)
  assert process.receive(heard, 1000) == Ok(Watched)
  watcher.changed(name)
  process.send(asked(questions).reply, Ok([audit.position("a", 1, None)]))
  watcher.watch(name, reader)
  assert process.receive(heard, 1000) == Ok(Watched)
  assert process.receive(questions, 150) == Error(Nil)
}

pub fn a_reader_retrying_the_same_position_does_not_loop_on_one_hint_test() -> Nil {
  let #(name, _, questions) = start_every(10_000)
  let #(pid, heard) = stream(name, "a", 1)
  watcher.changed(name)
  process.send(asked(questions).reply, Ok([audit.position("a", 2, None)]))
  assert process.receive(heard, 1000) == Ok(News)
  // The stream tried to read the page but could not send it.
  watcher.watch(
    name,
    watcher.Reader(pid, "a", 1, ffi.monotonic_ms(), process.send(heard, _)),
  )
  assert process.receive(heard, 1000) == Ok(Watched)
  assert process.receive(questions, 150) == Error(Nil)
}

pub fn a_lost_hint_is_repaired_by_the_next_poll_test() -> Nil {
  let #(name, _, questions) = start_every(100)
  let #(_, heard) = stream(name, "a", 1)
  watcher.changed(name)
  process.send(asked(questions).reply, Ok([audit.position("a", 1, None)]))
  // A later write had no hint.
  let poll = asked(questions)
  assert poll.turns == ["a"]
  assert process.receive(heard, 0) == Error(Nil)
  process.send(poll.reply, Ok([audit.position("a", 2, None)]))
  assert process.receive(heard, 1000) == Ok(News)
}

pub fn a_quiet_journal_is_not_asked_twice_a_second_test() -> Nil {
  let #(name, _, questions) = start_every(watcher.period_ms)
  let #(_, _) = stream(name, "a", 1)
  assert process.receive(questions, 750) == Error(Nil)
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

pub fn a_replacement_watcher_does_not_inherit_an_old_read_test() -> Nil {
  let #(name, old, questions) = start_every(10_000)
  let #(_, _) = stream(name, "a", 1)
  watcher.changed(name)
  let question = asked(questions)
  let monitor = process.monitor(old)
  process.unlink(old)
  process.kill(old)
  let assert Ok(_) =
    process.new_selector()
    |> process.select_specific_monitor(monitor, fn(_) { Nil })
    |> process.selector_receive(1000)

  let find = fn(turns) { process.call_forever(questions, Question(turns, _)) }
  let assert Ok(_) = watcher.start(name, find, period_ms: 10_000)
  let #(_, heard) = stream(name, "a", 2)
  // An old answer arriving at the new watcher would send it back to read.
  process.send(question.reply, Ok([audit.position("a", 1, None)]))
  assert process.receive(heard, 150) == Error(Nil)
}

pub fn a_missing_watcher_is_not_heard_test() -> Nil {
  let heard = process.new_subject()
  watcher.watch(
    process.new_name("nobody"),
    watcher.Reader(process.self(), "a", 1, ffi.monotonic_ms(), process.send(
      heard,
      _,
    )),
  )
  assert process.receive(heard, 50) == Error(Nil)
}
