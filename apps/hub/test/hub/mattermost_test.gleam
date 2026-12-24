//// Mattermost as a second surface of the personal agent, on a real PostgreSQL.

import gleam/erlang/process
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/context.{Context}
import hub/mattermost/poller
import hub/mattermost_support.{
  type Hub, type Person, Sent, linked, pass, person, post, said,
}
import hub/send_support
import hub/support
import mattermost
import sessions

fn session(hub: Hub, person: Person) -> String {
  let assert Ok(id) =
    hub.context.conversations.open(
      person.id,
      "mattermost",
      support.fresh("unused"),
    )
  id
}

fn entries(hub: Hub, person: Person) -> List(sessions.Entry) {
  case sessions.read_session(hub.context.turns, session(hub, person)) {
    Ok(entries) -> entries
    Error(sessions.UnknownSession) -> []
    Error(refusal) -> panic as string.inspect(refusal)
  }
}

/// The engine takes the turn of this message.
fn claim(hub: Hub, text: String) -> support.Turn {
  let #(key, body) = support.claim_until(hub.context, text, 1000)
  support.Turn(
    id: support.text_of(body, "turn_id"),
    token: support.text_of(body, "token"),
    claim_key: key,
  )
}

fn finish(hub: Hub, turn: support.Turn) -> Nil {
  let assert Ok(_) =
    sessions.complete_turn(
      hub.context.turns,
      turn_id: turn.id,
      claim_number: 1,
      answer: "{\"text\":\"the answer\"}",
      private_draft: "the draft",
    )
  Nil
}

pub fn an_unlinked_account_is_refused_and_opens_no_turn_test() {
  use hub <- mattermost_support.hub
  let person = person()
  let hello = post(person, "hello")
  pass(hub, person, [hello])
  let assert [reply] = said(hub, person)
  assert string.contains(reply, "not linked")
  assert string.contains(reply, "/mattermost")
  assert entries(hub, person) == []
  pass(hub, person, [hello])
  assert said(hub, person) == []
}

pub fn a_link_code_links_the_account_test() {
  use hub <- mattermost_support.hub
  let person = person()
  let assert Ok(code) = mattermost.issue_code(hub.store, person.id)
  pass(hub, person, [post(person, "Link " <> code)])
  let assert [reply] = said(hub, person)
  assert string.contains(reply, "linked")
  assert mattermost.person_of(hub.store, person.account) == Ok(Some(person.id))
  pass(hub, person, [post(person, "link " <> code)])
  let assert [again] = said(hub, person)
  assert string.contains(again, "expired")
  assert entries(hub, person) == []
}

pub fn a_person_who_left_is_refused_test() {
  use hub <- mattermost_support.hub
  let person = linked(hub)
  let gone =
    mattermost_support.Hub(
      ..hub,
      context: Context(..hub.context, is_active: fn(_) { Ok(False) }),
    )
  pass(gone, person, [post(person, "hello")])
  let assert [reply] = said(gone, person)
  assert string.contains(reply, "access")
  assert entries(hub, person) == []
}

pub fn a_message_opens_a_turn_of_the_person_and_gets_its_answer_once_test() {
  use hub <- mattermost_support.hub
  let person = linked(hub)
  let text = support.fresh("question")
  let question = post(person, text)
  pass(hub, person, [question])
  let assert [entry] = entries(hub, person)
  assert entry.text == text
  assert said(hub, person) == []
  finish(hub, claim(hub, text))
  pass(hub, person, [question])
  let assert [result] = said(hub, person)
  assert string.contains(result, "the answer")
  assert string.contains(result, "the draft")
  pass(hub, person, [question])
  assert said(hub, person) == []
  assert list.length(entries(hub, person)) == 1
}

pub fn a_crash_between_accept_and_store_opens_no_second_turn_test() {
  use hub <- mattermost_support.hub
  let person = linked(hub)
  let question = post(person, support.fresh("question"))
  let assert Ok(_) =
    hub.context.accept_message(
      session(hub, person),
      "mm-" <> question.id,
      question.message,
      person.id,
    )
  pass(hub, person, [question])
  assert list.length(entries(hub, person)) == 1
  assert mattermost.is_handled(hub.store, question.id) == Ok(True)
}

pub fn a_retryable_refusal_keeps_the_post_and_the_order_test() {
  use hub <- mattermost_support.hub
  let person = linked(hub)
  let busy =
    mattermost_support.Hub(
      ..hub,
      context: Context(..hub.context, accept_message: fn(_, _, _, _) {
        Error(sessions.TryAgain)
      }),
    )
  let first = post(person, "first")
  let second =
    mattermost.Post(..post(person, "second"), create_at: 9_000_000_000_001)
  pass(busy, person, [second, first])
  assert mattermost.is_handled(hub.store, first.id) == Ok(False)
  assert mattermost.cursor(hub.store, person.channel.id) == Ok(0)
  pass(hub, person, [second, first])
  assert list.map(entries(hub, person), fn(entry) { entry.text })
    == ["first", "second"]
}

pub fn a_final_refusal_is_answered_and_handled_test() {
  use hub <- mattermost_support.hub
  let person = linked(hub)
  let empty = post(person, "")
  pass(hub, person, [empty])
  let assert [_] = said(hub, person)
  assert mattermost.is_handled(hub.store, empty.id) == Ok(True)
}

pub fn channels_that_others_see_are_never_read_or_written_test() {
  use hub <- mattermost_support.hub
  let person = linked(hub)
  let name = person.channel.name
  let channels =
    list.map(["O", "P", "G"], fn(kind) {
      mattermost.Channel(
        ..person.channel,
        id: support.fresh(kind),
        kind:,
        name:,
      )
    })
  let foreign =
    mattermost.Channel(
      ..person.channel,
      id: support.fresh("foreign"),
      name: person.account <> "__" <> "someone",
    )
  let channels = [foreign, ..channels]
  let posts =
    list.map(channels, fn(channel) { #(channel.id, post(person, "secret")) })
  poller.pass(
    mattermost_support.with_mattermost(hub, channels, posts, fn(channel, text) {
      process.send(hub.sent, Sent(channel, text))
      Ok(Nil)
    }),
  )
  assert mattermost_support.drain(hub.reads) == []
  let ids = list.map(channels, fn(channel) { channel.id })
  assert list.filter(mattermost_support.drain(hub.sent), fn(sent) {
      list.contains(ids, sent.channel)
    })
    == []
  assert entries(hub, person) == []
}

pub fn a_post_of_another_account_or_of_the_system_is_ignored_test() {
  use hub <- mattermost_support.hub
  let person = linked(hub)
  let posts = [
    mattermost.Post(..post(person, "mine"), user_id: mattermost_support.bot),
    mattermost.Post(..post(person, "other"), user_id: "somebody"),
    mattermost.Post(..post(person, "joined"), kind: "system_join_channel"),
    mattermost.Post(..post(person, "removed"), delete_at: 5),
  ]
  pass(hub, person, posts)
  assert said(hub, person) == []
  assert entries(hub, person) == []
}

pub fn a_result_that_was_not_posted_is_posted_later_test() {
  use hub <- mattermost_support.hub
  let person = linked(hub)
  let text = support.fresh("question")
  let question = post(person, text)
  pass(hub, person, [question])
  finish(hub, claim(hub, text))
  poller.pass(
    mattermost_support.with_mattermost(hub, [person.channel], [], fn(_, _) {
      Error("status 500")
    }),
  )
  pass(hub, person, [])
  assert list.length(said(hub, person)) == 1
}

pub fn a_result_is_not_delivered_after_unlink_or_relink_test() {
  use hub <- mattermost_support.hub
  let unlinked = linked(hub)
  let relinked = linked(hub)
  let first = support.fresh("question")
  let second = support.fresh("question")
  pass(hub, unlinked, [post(unlinked, first)])
  pass(hub, relinked, [post(relinked, second)])
  let turns = [claim(hub, first), claim(hub, second)]
  list.each(turns, finish(hub, _))
  let assert Ok(Nil) = mattermost.unlink(hub.store, unlinked.id)
  mattermost_support.link(hub, relinked.account, support.fresh("other"))
  pass(hub, unlinked, [])
  assert said(hub, unlinked) == []
  // Linking back brings nothing: the result was dropped.
  mattermost_support.link(hub, unlinked.account, unlinked.id)
  mattermost_support.link(hub, relinked.account, relinked.id)
  pass(hub, unlinked, [])
  pass(hub, relinked, [])
  assert said(hub, unlinked) == []
  assert said(hub, relinked) == []
}

pub fn a_stopped_turn_is_reported_test() {
  use hub <- mattermost_support.hub
  let person = linked(hub)
  let text = support.fresh("question")
  pass(hub, person, [post(person, text)])
  let turn = claim(hub, text)
  let assert Ok(_) =
    sessions.fail_turn(
      hub.context.turns,
      turn_id: turn.id,
      claim_number: 1,
      code: "model_down",
    )
  pass(hub, person, [])
  assert said(hub, person) == ["failed: model_down"]
}

/// A turn that waits, and the card that the bot showed with its code.
fn asked(hub: Hub) -> #(Person, support.Turn, String) {
  let person = linked(hub)
  let text = support.fresh("question")
  pass(hub, person, [post(person, text)])
  let turn = claim(hub, text)
  let assert #(200, _) =
    send_support.send(hub.context, turn, "c1", send_support.arguments)
  let assert #(200, _) = send_support.wait(hub.context, turn)
  pass(hub, person, [])
  let assert [card] = said(hub, person)
  assert string.contains(card, send_support.arguments)
  let assert Ok(#(_, rest)) = string.split_once(card, "`approve ")
  let assert Ok(#(code, _)) = string.split_once(rest, "`")
  assert string.length(code) >= 13
  // Once for each question.
  pass(hub, person, [])
  assert said(hub, person) == []
  #(person, turn, code)
}

pub fn the_answer_from_mattermost_is_the_record_that_the_web_sees_test() {
  use hub <- mattermost_support.hub
  let #(person, turn, code) = asked(hub)
  let card = mattermost_support.open_card(hub, turn.id)
  pass(hub, person, [post(person, "approve " <> code)])
  assert said(hub, person) == ["Approved."]
  assert mattermost_support.answer_web(
      hub,
      person.id,
      session(hub, person),
      turn.id,
      card,
      "deny",
    )
    == #(409, "{\"error\":\"approval_closed\"}")
  pass(hub, person, [post(person, "approve " <> code)])
  let assert [again] = said(hub, person)
  assert string.contains(again, "already answered")
  assert entries(hub, person) |> list.length == 1
}

pub fn the_web_answers_first_and_mattermost_is_too_late_test() {
  use hub <- mattermost_support.hub
  let #(person, turn, code) = asked(hub)
  let card = mattermost_support.open_card(hub, turn.id)
  assert mattermost_support.answer_web(
      hub,
      person.id,
      session(hub, person),
      turn.id,
      card,
      "deny",
    )
    == #(200, "{\"state\":\"denied\",\"replayed\":false}")
  pass(hub, person, [post(person, "approve " <> code)])
  let assert [late] = said(hub, person)
  assert string.contains(late, "already answered")
}

pub fn only_the_account_that_got_the_card_answers_it_test() {
  use hub <- mattermost_support.hub
  let #(person, turn, code) = asked(hub)
  let other = linked(hub)
  pass(hub, other, [post(other, "approve " <> code)])
  assert said(hub, other) == ["No such confirmation."]
  // The account now belongs to another person.
  mattermost_support.link(hub, person.account, support.fresh("other"))
  pass(hub, person, [post(person, "approve " <> code)])
  assert said(hub, person) == ["No such confirmation."]
  let _ = mattermost_support.open_card(hub, turn.id)
  Nil
}
