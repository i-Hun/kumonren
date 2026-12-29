//// A question of the agent in Mattermost: a number, the text of an option or
//// own words answer it, and any other post stays a message.

import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/context
import hub/mattermost_support.{type Hub, type Person}
import hub/question_support
import hub/support
import mattermost
import people
import questions
import sessions

/// A turn that waits: its person, its message, what the bot said and the
/// question.
fn waiting(
  hub: Hub,
  arguments: String,
) -> #(Person, String, String, questions.Question) {
  let person = mattermost_support.linked(hub)
  let text = support.fresh("question")
  mattermost_support.pass(hub, person, [mattermost_support.post(person, text)])
  let #(key, body) = support.claim_until(hub.context, text, 1000)
  let turn =
    support.Turn(
      id: support.text_of(body, "turn_id"),
      token: support.text_of(body, "token"),
      claim_key: key,
    )
  question_support.waits(hub.context, turn, arguments)
  mattermost_support.pass(hub, person, [])
  let assert [card] = mattermost_support.said(hub, person)
  let assert Ok(Some(question)) = questions.open(hub.database, turn.id)
  #(person, text, card, question)
}

fn asked(hub: Hub) -> #(Person, String, questions.Question) {
  let #(person, text, card, question) = waiting(hub, question_support.arguments)
  assert string.contains(card, "```\nWhich month?")
  assert string.contains(card, "1. November  (taken without an answer)\n")
  assert string.contains(card, "2. December\n")
  // Once for each question.
  mattermost_support.pass(hub, person, [])
  assert mattermost_support.said(hub, person) == []
  let assert Ok(#(deadline, _)) = string.split_once(question.expires_at, ".")
  assert string.contains(card, string.replace(deadline, "T", " ") <> " UTC")
  #(person, text, question)
}

fn say(hub: Hub, person: Person, text: String) -> List(String) {
  mattermost_support.pass(hub, person, [mattermost_support.post(person, text)])
  mattermost_support.said(hub, person)
}

fn state(hub: Hub, question: questions.Question) -> questions.State {
  let assert Ok(Some(found)) = questions.find(hub.database, question.id)
  found.state
}

/// The messages of the conversation that the bot opened.
fn messages(hub: Hub, person: Person) -> List(String) {
  let assert Ok(id) = hub.context.conversations.find(person.id, "mattermost")
  let assert Ok(entries) = sessions.read_session(hub.context.turns, id)
  list.map(entries, fn(entry) { entry.text })
}

pub fn a_number_answers_the_question_test() -> Nil {
  use hub <- mattermost_support.hub
  let #(person, text, question) = asked(hub)
  assert say(hub, person, " 2 ") == ["Answered:\n```\nDecember\n```"]
  assert state(hub, question) == questions.Answered("December")
  // The same again, before the turn goes on, is no new message.
  assert say(hub, person, "december") == ["Answered:\n```\nDecember\n```"]
  assert messages(hub, person) == [text]
}

pub fn an_option_may_look_like_a_command_test() -> Nil {
  use hub <- mattermost_support.hub
  let arguments =
    string.replace(question_support.arguments, "December", "Approve draft")
  let #(person, _, _, question) = waiting(hub, arguments)
  assert say(hub, person, "approve draft")
    == ["Answered:\n```\nApprove draft\n```"]
  assert state(hub, question) == questions.Answered("Approve draft")
}

pub fn own_words_answer_the_question_test() -> Nil {
  use hub <- mattermost_support.hub
  let #(person, text, question) = asked(hub)
  assert say(hub, person, "Answer January, week one")
    == ["Answered:\n```\nJanuary, week one\n```"]
  assert state(hub, question) == questions.Answered("January, week one")
  assert messages(hub, person) == [text]
}

pub fn another_post_is_a_message_and_answers_nothing_test() -> Nil {
  use hub <- mattermost_support.hub
  let #(person, text, question) = asked(hub)
  assert say(hub, person, "3") == []
  assert say(hub, person, "Look at December too") == []
  assert state(hub, question) == questions.Open
  assert messages(hub, person) == [text, "3", "Look at December too"]
}

pub fn a_number_of_somebody_else_answers_nothing_test() -> Nil {
  use hub <- mattermost_support.hub
  let #(_, _, question) = asked(hub)
  let other = mattermost_support.linked(hub)
  assert say(hub, other, "2") == []
  assert state(hub, question) == questions.Open
  assert messages(hub, other) == ["2"]
}

pub fn an_answer_with_a_file_is_a_message_test() -> Nil {
  use hub <- mattermost_support.hub
  let #(person, _, question) = asked(hub)
  let file = mattermost.File(id: "f1", name: "a.txt", bytes: 1)
  let post =
    mattermost.Post(..mattermost_support.post(person, "2"), files: [file])
  mattermost_support.pass(hub, person, [post])
  assert !list.any(mattermost_support.said(hub, person), string.contains(
    _,
    "Answered",
  ))
  assert state(hub, question) == questions.Open
}

pub fn a_number_after_the_end_of_the_turn_is_a_message_test() -> Nil {
  use hub <- mattermost_support.hub
  let #(person, text, question) = asked(hub)
  let assert Ok(id) = hub.context.conversations.find(person.id, "mattermost")
  let turn_id = question.turn_id
  let assert Ok(sessions.StoppedNow) =
    sessions.stop_turn(hub.context.turns, session_id: id, turn_id:)
  assert say(hub, person, "2") == ["stopped"]
  assert state(hub, question) == questions.Open
  assert messages(hub, person) == [text, "2"]
}

/// Who may not start a turn may not end its wait either.
pub fn a_person_who_is_held_or_turned_away_answers_nothing_test() -> Nil {
  use hub <- mattermost_support.hub
  let #(person, _, question) = asked(hub)
  let as_if = fn(word) {
    mattermost_support.Hub(
      ..hub,
      context: context.Context(..hub.context, may_start: fn(_) { word }),
    )
  }
  let away = as_if(Error(people.NotSignedIn))
  let post = mattermost_support.post(person, "2")
  mattermost_support.pass(away, person, [post])
  assert state(hub, question) == questions.Open
  let closed = as_if(Error(people.PersonDisabled))
  mattermost_support.pass(closed, person, [post])
  assert mattermost_support.said(hub, person)
    |> list.any(string.contains(_, "was closed"))
  assert state(hub, question) == questions.Open
}
