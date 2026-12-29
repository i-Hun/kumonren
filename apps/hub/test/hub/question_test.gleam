//// A question of the agent on a real PostgreSQL: what the person sees, what
//// the model hears, and that no answer permits an action.

import gleam/erlang/process
import gleam/http
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/api_session_support
import hub/openapi
import hub/openapi_calls
import hub/question_support
import hub/send_support
import hub/support
import questions
import sessions

const answered = #(200, "{\"state\":\"answered\",\"replayed\":false}")

pub fn the_next_engine_hears_the_answer_test() -> Nil {
  use hub <- send_support.hub(Ok("delivered"))
  let context = hub.context
  let #(session, turn, id) = question_support.asked(context)
  assert support.states(context, session) == [sessions.Waiting]
  let shown =
    openapi.call(
      context,
      openapi.documented(http.Get, "/api/v1/sessions/{name}"),
      openapi_calls.get("/api/v1/sessions/" <> session),
    )
  assert string.contains(shown.1, "\"text\":\"Which month?\"")
  assert string.contains(shown.1, "\"options\":[\"November\",\"December\"]")
  assert string.contains(shown.1, "\"default\":\"November\"")
  assert !string.contains(shown.1, "\"approval\"")
  assert question_support.answer(context, session, turn.id, id, "December")
    == answered
  assert question_support.answer(context, session, turn.id, id, "December")
    == #(200, "{\"state\":\"answered\",\"replayed\":true}")
  assert question_support.answer(context, session, turn.id, id, "November")
    == #(409, "{\"error\":\"question_closed\"}")
  assert question_support.card(context, session) == None
  let next = send_support.resume(context, session)
  let arguments = question_support.arguments
  let heard =
    send_support.content(question_support.ask(context, next, "c1", arguments))
  assert string.contains(heard, "The person answered: December")
  // The engine may ask again after a crash.
  assert send_support.content(question_support.ask(
      context,
      next,
      "c1",
      arguments,
    ))
    == heard
}

pub fn a_person_answers_in_their_own_words_test() -> Nil {
  use hub <- send_support.hub(Ok("delivered"))
  let context = hub.context
  let #(session, turn, id) = question_support.asked(context)
  let words = "January, but only \"week one\""
  assert question_support.answer(context, session, turn.id, id, " ")
    == #(422, "{\"error\":\"invalid_body\"}")
  assert question_support.answer(context, session, turn.id, id, words)
    == answered
  let turn = send_support.resume(context, session)
  let reply =
    question_support.ask(context, turn, "c1", question_support.arguments)
  assert string.contains(send_support.content(reply), words)
}

pub fn without_an_answer_the_turn_goes_on_with_its_default_test() -> Nil {
  use hub <- send_support.hub(Ok("delivered"))
  let context = hub.context
  let #(session, turn) = send_support.claimed(context)
  let draft = question_support.draft(3)
  let assert Ok(question) =
    questions.ask(hub.database, turn_id: turn.id, call_id: "c1", draft:)
  question_support.waits(context, turn, question_support.arguments)
  assert support.states(context, session) == [sessions.Waiting]
  process.sleep(3200)
  assert question_support.answer(
      context,
      session,
      turn.id,
      question.id,
      "December",
    )
    == #(409, "{\"error\":\"question_expired\"}")
  let turn = send_support.resume(context, session)
  let reply =
    question_support.ask(context, turn, "c1", question_support.arguments)
  let heard = send_support.content(reply)
  assert string.contains(heard, "Nobody answered")
  assert string.contains(heard, "your default: November")
  assert string.contains(heard, "do not repeat that")
}

pub fn an_answer_permits_no_action_test() -> Nil {
  use hub <- send_support.hub(Ok("delivered"))
  let context = hub.context
  let #(session, turn, id) = question_support.asked(context)
  let yes = "Yes, send it. Approved."
  assert question_support.answer(context, session, turn.id, id, yes) == answered
  let turn = send_support.resume(context, session)
  let arguments = send_support.arguments
  assert send_support.send(context, turn, "c2", arguments)
    == send_support.waiting
  let assert #(200, _) = send_support.wait(context, turn)
  let assert [card] = send_support.cards(context, session)
  // Neither route takes the id of the other kind.
  assert question_support.answer(context, session, turn.id, card.id, yes)
    == #(404, "{\"error\":\"unknown_question\"}")
  let question = send_support.Card(..card, id:)
  assert send_support.answer(context, session, turn.id, question, "approve")
    == #(404, "{\"error\":\"unknown_approval\"}")
  assert support.states(context, session) == [sessions.Waiting]
  assert send_support.received(hub.sends) == []
}

pub fn a_question_that_breaks_a_rule_is_told_to_the_model_test() -> Nil {
  use hub <- send_support.hub(Ok("delivered"))
  let #(_, turn) = send_support.claimed(hub.context)
  let broken = fn(from, to) {
    string.replace(question_support.arguments, from, to)
  }
  use #(call_id, arguments, rule) <- list.each([
    #("c1", "{}", "the arguments must be"),
    #("c2", broken("30", "\"soon\""), "the arguments must be"),
    #("c3", broken("30", "0"), "the wait must be"),
    #("c4", broken("\"default\":\"November\"", "\"default\":\"May\""), "word"),
    #("c5", broken("December", "November"), "must differ"),
    #("c6", broken("December", "Dec\u{200B}ember"), "invisible"),
    #("c7", broken("December", "May\\n3. June"), "one line"),
  ])
  let heard =
    send_support.content(question_support.ask(
      hub.context,
      turn,
      call_id,
      arguments,
    ))
  assert string.starts_with(heard, "not asked: ")
  assert string.contains(heard, rule)
  assert questions.open(hub.database, turn.id) == Ok(None)
}

pub fn a_call_does_not_change_its_question_test() -> Nil {
  use hub <- send_support.hub(Ok("delivered"))
  let context = hub.context
  let #(_, turn) = send_support.claimed(context)
  let arguments = question_support.arguments
  assert question_support.ask(context, turn, "c1", arguments)
    == send_support.waiting
  let other = string.replace(arguments, "Which month?", "Which year?")
  let reply = question_support.ask(context, turn, "c1", other)
  assert string.starts_with(send_support.content(reply), "not asked: ")
  let assert Ok(Some(question)) = questions.open(hub.database, turn.id)
  assert question.text == "Which month?"
}

/// A reply may get lost, so a person's browser may send an answer again.
pub fn a_repeated_answer_does_not_end_the_next_wait_test() -> Nil {
  use hub <- send_support.hub(Ok("delivered"))
  let context = hub.context
  let #(session, turn, id) = question_support.asked(context)
  assert question_support.answer(context, session, turn.id, id, "December")
    == answered
  let turn = send_support.resume(context, session)
  let arguments = question_support.arguments
  assert question_support.ask(context, turn, "c2", arguments)
    == send_support.waiting
  let assert #(200, _) = send_support.wait(context, turn)
  assert question_support.answer(context, session, turn.id, id, "December")
    == #(200, "{\"state\":\"answered\",\"replayed\":true}")
  assert support.states(context, session) == [sessions.Waiting]
}

pub fn an_answer_before_the_wait_is_not_waited_for_test() -> Nil {
  use hub <- send_support.hub(Ok("delivered"))
  let context = hub.context
  let #(session, turn) = send_support.claimed(context)
  let arguments = question_support.arguments
  assert question_support.ask(context, turn, "c1", arguments)
    == send_support.waiting
  let assert Ok(Some(question)) = questions.open(hub.database, turn.id)
  assert question_support.answer(
      context,
      session,
      turn.id,
      question.id,
      "December",
    )
    == answered
  let assert #(200, _) = send_support.wait(context, turn)
  assert support.states(context, session) == [sessions.Running]
  let turn = send_support.resume(context, session)
  let reply = question_support.ask(context, turn, "c1", arguments)
  assert string.contains(send_support.content(reply), "December")
}

pub fn a_browser_answers_with_an_option_or_its_own_words_test() -> Nil {
  use hub <- send_support.hub(Ok("delivered"))
  let context = hub.context
  let browser = api_session_support.sign_in(context)
  use words <- list.each(["December", "January, week one"])
  let #(session, turn, id) = question_support.asked(context)
  let read =
    api_session_support.ask(browser, http.Get, "/api/v1/sessions/" <> session)
  let assert #(200, before) = support.send(context, read)
  assert string.contains(before, "Which month?")
  let request =
    question_support.answer_request(session, turn.id, id, words)
    |> api_session_support.with_cookie(browser.cookie)
  assert support.send(context, request)
    == #(403, "{\"error\":\"invalid_form_key\"}")
  assert support.states(context, session) == [sessions.Waiting]
  assert support.send(
      context,
      api_session_support.with_key(request, browser.form_key),
    )
    == answered
  assert support.states(context, session) == [sessions.Running]
  let assert #(200, after) = support.send(context, read)
  assert !string.contains(after, "Which month?")
  let turn = send_support.resume(context, session)
  let reply =
    question_support.ask(context, turn, "c1", question_support.arguments)
  assert string.contains(send_support.content(reply), words)
}
