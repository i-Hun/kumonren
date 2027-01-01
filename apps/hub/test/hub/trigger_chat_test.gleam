//// The result of a run of a trigger in the chat of its person, on PostgreSQL.

import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/time/timestamp
import hub/answer_note
import hub/context.{type Context}
import hub/mattermost/poller
import hub/mattermost_support.{type Hub, type Person, Hub, Sent}
import hub/steering_postgres_test as inbox
import hub/support
import hub/trigger_loop
import hub/trigger_loop_test as intake
import hub/wake_loop
import mattermost
import pog
import session_queue
import sessions
import trigger_wakes
import triggers

fn now() -> Int {
  let #(seconds, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  seconds
}

/// A person who wrote to the bot, so their chat is known.
fn with_chat(run: fn(Hub, Person) -> Nil) -> Nil {
  use hub <- mattermost_support.hub
  let person = mattermost_support.linked(hub)
  mattermost_support.pass(hub, person, [
    mattermost_support.post(person, "/start"),
  ])
  let _ = mattermost_support.said(hub, person)
  run(hub, person)
}

/// A context with the chat, where every send does what `send` says.
fn context(
  hub: Hub,
  person: Person,
  send: fn(String, String) -> Result(Nil, mattermost.ApiFailure),
) -> Context {
  mattermost_support.with_mattermost(hub, [person.channel], [], send)
}

fn working(hub: Hub, person: Person) -> Context {
  context(hub, person, fn(channel, text) {
    process.send(hub.sent, Sent(channel, text))
    Ok(Nil)
  })
}

/// Makes a trigger that is due and starts its run; the text of the run is new.
fn run(hub: Hub, person: Person, report: triggers.Report) -> #(String, String) {
  run_in(hub, person, report, None)
}

fn run_in(
  hub: Hub,
  person: Person,
  report: triggers.Report,
  conversation: option.Option(String),
) -> #(String, String) {
  let prompt = support.fresh("what is new")
  let draft =
    triggers.draft(
      None,
      "Morning report",
      prompt,
      conversation,
      triggers.once(now() - 5),
      None,
      report,
    )
  let assert Ok(id) =
    triggers.create(
      hub.context.database,
      person_id: person.id,
      draft:,
      now: now() - 9,
    )
  trigger_loop.pass(working(hub, person), now: now())
  let assert [past] = history(hub, person, id)
  let assert Some(triggers.Sent(conversation)) = past.outcome
  #(id, conversation)
}

fn history(hub: Hub, person: Person, id: String) -> List(triggers.Run) {
  let assert Ok(runs) =
    triggers.history(hub.context.database, person_id: person.id, id:)
  runs
}

fn delivery(
  hub: Hub,
  person: Person,
  id: String,
) -> option.Option(triggers.Delivery) {
  let assert [past] = history(hub, person, id)
  past.delivery
}

/// The message of the run in this conversation.
fn entry(hub: Hub, person: Person, conversation: String) -> sessions.Entry {
  let assert Ok(session_id) =
    trigger_loop.heard_in(hub.context, person.id, None, conversation)
  let assert Ok([entry]) = sessions.read_session(hub.context.turns, session_id:)
  entry
}

/// The engine answers the run of this conversation.
fn answer(hub: Hub, person: Person, conversation: String, text: String) -> Nil {
  let entry = entry(hub, person, conversation)
  let turn = mattermost_support.claim(hub, entry.text)
  let assert Ok(_) =
    sessions.complete_turn(
      hub.context.turns,
      turn_id: turn.id,
      claim_number: 1,
      answer: "{\"text\":\"" <> text <> "\"}",
      private_draft: "",
    )
  Nil
}

pub fn the_result_of_a_run_goes_to_the_chat_once_after_a_lost_receipt_test() -> Nil {
  use hub, person <- with_chat
  let losing = Hub(..hub, context: intake.lost_receipt(hub.context))
  let #(id, conversation) = run(losing, person, triggers.chat)
  assert delivery(hub, person, id) == Some(triggers.Pending(""))
  answer(hub, person, conversation, "two orders are late")
  poller.pass(working(hub, person))
  poller.pass(working(hub, person))
  let assert [said] = mattermost_support.said(hub, person)
  assert string.contains(said, "Morning report")
  assert string.contains(said, "two orders are late")
  assert delivery(hub, person, id) == Some(triggers.Delivered)
}

pub fn cancelling_a_queued_run_ends_its_chat_delivery_test() -> Nil {
  use hub, person <- with_chat
  let session = mattermost_support.session(hub, person)
  let assert Ok(_) =
    hub.context.accept_message(session, "first", "Working", person.id)
  let #(id, _) = run_in(hub, person, triggers.chat, Some("mattermost"))
  let assert [_, queued] = mattermost_support.entries(hub, person)
  assert delivery(hub, person, id) == Some(triggers.Pending(""))
  assert session_queue.cancel(hub.database, session, queued.sequence) == Ok(Nil)
  poller.pass(working(hub, person))
  assert mattermost_support.said(hub, person) == []
  let assert Ok(pending) = mattermost.pending(hub.store)
  assert !list.any(pending, fn(post) {
    post.session_id == session && post.sequence == queued.sequence
  })
  assert delivery(hub, person, id) == Some(triggers.Failed("message_cancelled"))
}

pub fn a_run_with_nothing_to_report_says_nothing_test() -> Nil {
  use hub, person <- with_chat
  let #(id, conversation) = run(hub, person, triggers.chat_if_news)
  let entry = entry(hub, person, conversation)
  assert string.contains(entry.text, "NOTHING TO REPORT")
  answer(hub, person, conversation, "Nothing to report.")
  poller.pass(working(hub, person))
  assert mattermost_support.said(hub, person) == []
  assert delivery(hub, person, id) == Some(triggers.Silent)
}

pub fn a_spare_answer_of_nothing_to_report_stays_silent_test() -> Nil {
  use hub, person <- with_chat
  let #(id, conversation) = run(hub, person, triggers.chat_if_news)
  let entry = entry(hub, person, conversation)
  let turn = mattermost_support.claim(hub, entry.text)
  let stored =
    answer_note.store(
      "{\"text\":\"Nothing to report.\"}",
      ["Answered by local (spare model)."],
      [],
    )
  let assert Ok(_) =
    sessions.complete_turn(
      hub.context.turns,
      turn_id: turn.id,
      claim_number: 1,
      answer: stored,
      private_draft: "",
    )
  poller.pass(working(hub, person))
  assert mattermost_support.said(hub, person) == []
  assert delivery(hub, person, id) == Some(triggers.Silent)
}

pub fn news_is_sent_by_a_run_that_may_be_quiet_test() -> Nil {
  use hub, person <- with_chat
  let #(id, conversation) = run(hub, person, triggers.chat_if_news)
  answer(hub, person, conversation, "one order is late")
  poller.pass(working(hub, person))
  assert list.length(mattermost_support.said(hub, person)) == 1
  assert delivery(hub, person, id) == Some(triggers.Delivered)
}

pub fn the_person_sees_a_send_that_failed_test() -> Nil {
  use hub, person <- with_chat
  let #(id, conversation) = run(hub, person, triggers.chat)
  answer(hub, person, conversation, "late")
  poller.pass(context(hub, person, fn(_, _) { Error(mattermost.refused(500)) }))
  assert delivery(hub, person, id) == Some(triggers.Pending("not_sent"))
  // It is sent again.
  poller.pass(working(hub, person))
  assert list.length(mattermost_support.said(hub, person)) == 1
  assert delivery(hub, person, id) == Some(triggers.Delivered)
}

/// Moves these times of the run that waits into the past.
fn aged(hub: Hub, person: Person, times: List(String), hours: Int) -> Nil {
  use time <- list.each(times)
  let assert Ok(pog.Returned(count: 1, ..)) =
    pog.query(
      "update mattermost.post set "
      <> time
      <> " = "
      <> time
      <> " - make_interval(hours => $1) where person_id = $2 and done_at is null",
    )
    |> pog.parameter(pog.int(hours))
    |> pog.parameter(pog.text(person.id))
    |> pog.execute(hub.database)
  Nil
}

pub fn a_result_is_given_up_after_hours_of_refusals_and_not_of_silence_test() -> Nil {
  use hub, person <- with_chat
  let #(id, conversation) = run(hub, person, triggers.chat)
  answer(hub, person, conversation, "late")
  let refused =
    context(hub, person, fn(_, _) { Error(mattermost.refused(500)) })
  poller.pass(refused)
  aged(hub, person, ["failing_since", "failed_at"], 60)
  poller.pass(refused)
  assert delivery(hub, person, id) == Some(triggers.Pending("not_sent"))
  aged(hub, person, ["failing_since"], 7)
  poller.pass(refused)
  assert delivery(hub, person, id) == Some(triggers.Failed("not_sent"))
  poller.pass(working(hub, person))
  assert mattermost_support.said(hub, person) == []
}

pub fn a_result_of_a_person_who_unlinked_is_not_sent_test() -> Nil {
  use hub, person <- with_chat
  let #(id, conversation) = run(hub, person, triggers.chat)
  answer(hub, person, conversation, "late")
  let assert Ok(Nil) = mattermost.unlink(hub.store, person.id)
  poller.pass(working(hub, person))
  assert mattermost_support.said(hub, person) == []
  assert delivery(hub, person, id) == Some(triggers.Failed("chat_not_linked"))
}

/// The conversation of the chat, with one question already answered.
fn talked(hub: Hub, person: Person) -> String {
  let hello = support.fresh("hello")
  mattermost_support.pass(hub, person, [mattermost_support.post(person, hello)])
  mattermost_support.finish(hub, mattermost_support.claim(hub, hello))
  poller.pass(working(hub, person))
  let _ = mattermost_support.said(hub, person)
  mattermost_support.session(hub, person)
}

/// The person writes in the chat while `turn` works, and the turn reads it.
fn asks(hub: Hub, person: Person, turn: support.Turn, question: String) -> Nil {
  mattermost_support.pass(hub, person, [
    mattermost_support.post(person, question),
  ])
  let read =
    list.map(inbox.pending(hub.context, turn), fn(message) {
      inbox.correction(message.0, message.1)
    })
  let key = support.fresh("steering")
  let assert #(200, _) = inbox.record(hub.context, turn, key, read)
  Nil
}

fn complete(hub: Hub, turn: support.Turn, text: String) -> Nil {
  let assert Ok(_) =
    sessions.complete_turn(
      hub.context.turns,
      turn_id: turn.id,
      claim_number: 1,
      answer: "{\"text\":\"" <> text <> "\"}",
      private_draft: "",
    )
  Nil
}

pub fn a_quiet_run_that_read_a_question_answers_it_test() -> Nil {
  use hub, person <- with_chat
  let session = talked(hub, person)
  let #(id, _) = run_in(hub, person, triggers.chat_if_news, Some("mattermost"))
  let assert [_, run] = mattermost_support.entries(hub, person)
  let turn = mattermost_support.claim(hub, run.text)
  asks(hub, person, turn, support.fresh("who is on call"))
  complete(hub, turn, "NOTHING TO REPORT")
  poller.pass(working(hub, person))
  poller.pass(working(hub, person))
  let assert [_] = mattermost_support.said(hub, person)
  assert delivery(hub, person, id) == Some(triggers.Delivered)
  let assert Ok(pending) = mattermost.pending(hub.store)
  assert !list.any(pending, fn(post) { post.session_id == session })
}

pub fn a_question_that_joined_a_turn_of_the_web_is_answered_once_test() -> Nil {
  use hub, person <- with_chat
  let session = talked(hub, person)
  let text = support.fresh("from the web")
  let assert Ok(_) =
    hub.context.accept_message(session, support.fresh("web"), text, person.id)
  let turn = mattermost_support.claim(hub, text)
  asks(hub, person, turn, support.fresh("and the orders"))
  asks(hub, person, turn, support.fresh("and the stock"))
  poller.pass(working(hub, person))
  assert mattermost_support.said(hub, person) == []
  complete(hub, turn, "both are fine")
  poller.pass(working(hub, person))
  poller.pass(working(hub, person))
  let assert [said] = mattermost_support.said(hub, person)
  assert string.contains(said, "both are fine")
}

pub fn a_woken_turn_in_the_chat_sends_its_answer_there_test() -> Nil {
  use hub, person <- with_chat
  let session = talked(hub, person)
  let wake = support.fresh("wake")
  let assert Ok(Nil) =
    trigger_wakes.add(
      hub.context.database,
      wake,
      person.id,
      session,
      person.id,
      7,
      "ready",
    )
  wake_loop.pass(working(hub, person), fn(_, _, _) {
    Ok(#(False, "ended with exit code 0", wake))
  })
  let assert [_, woken] = mattermost_support.entries(hub, person)
  let turn = mattermost_support.claim(hub, woken.text)
  complete(hub, turn, "the build passed")
  poller.pass(working(hub, person))
  poller.pass(working(hub, person))
  let assert [said] = mattermost_support.said(hub, person)
  assert string.contains(said, "the build passed")
}

pub fn a_quiet_run_that_joined_a_quiet_run_stays_silent_test() -> Nil {
  use hub, person <- with_chat
  let session = talked(hub, person)
  let #(_, _) = run_in(hub, person, triggers.chat_if_news, Some("mattermost"))
  let assert [_, run] = mattermost_support.entries(hub, person)
  let turn = mattermost_support.claim(hub, run.text)
  let #(_, _) = run_in(hub, person, triggers.chat_if_news, Some("mattermost"))
  let assert [#(sequence, text)] = inbox.pending(hub.context, turn)
  let assert #(200, _) =
    inbox.record(hub.context, turn, "joined", [
      inbox.correction(sequence, text),
    ])
  complete(hub, turn, "NOTHING TO REPORT")
  poller.pass(working(hub, person))
  poller.pass(working(hub, person))
  assert mattermost_support.said(hub, person) == []
  let assert Ok(pending) = mattermost.pending(hub.store)
  assert !list.any(pending, fn(post) { post.session_id == session })
}

/// A run with a chat report joins a turn of the web and says nothing of its
/// own, so it must not keep the answer from the question after it.
pub fn a_question_after_a_run_that_joined_a_web_turn_is_answered_test() -> Nil {
  use hub, person <- with_chat
  let session = talked(hub, person)
  let text = support.fresh("from the web")
  let assert Ok(_) =
    hub.context.accept_message(session, support.fresh("web"), text, person.id)
  let turn = mattermost_support.claim(hub, text)
  let #(_, _) = run_in(hub, person, triggers.chat, Some("mattermost"))
  asks(hub, person, turn, support.fresh("and the stock"))
  complete(hub, turn, "both are fine")
  poller.pass(working(hub, person))
  poller.pass(working(hub, person))
  let assert [said] = mattermost_support.said(hub, person)
  assert string.contains(said, "both are fine")
}

/// A turn that waits takes nothing in: a message then is the next one. After it
/// resumes, a question joins it, not the message that waits its turn.
pub fn a_question_behind_a_queued_message_gets_the_answer_of_its_turn_test() -> Nil {
  use hub, person <- with_chat
  let session = talked(hub, person)
  let text = support.fresh("from the web")
  let assert Ok(_) =
    hub.context.accept_message(session, support.fresh("web"), text, person.id)
  let turn = mattermost_support.claim(hub, text)
  let pause = fn(until) {
    let assert Ok(_) =
      pog.query(
        "update sessions.turn set waiting_until = "
        <> until
        <> " where turn_id = $1",
      )
      |> pog.parameter(pog.text(turn.id))
      |> pog.execute(hub.database)
    Nil
  }
  pause("now() + interval '1 hour'")
  mattermost_support.pass(hub, person, [
    mattermost_support.post(person, support.fresh("queued")),
  ])
  pause("null")
  asks(hub, person, turn, support.fresh("and the stock"))
  complete(hub, turn, "stock is fine")
  poller.pass(working(hub, person))
  let assert [said] = mattermost_support.said(hub, person)
  assert string.contains(said, "stock is fine")
}
