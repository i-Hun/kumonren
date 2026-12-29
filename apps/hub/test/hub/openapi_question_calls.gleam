//// The calls of the answer to a question: success and each error.

import gleam/erlang/process
import gleam/json
import gleam/option.{None}
import gleam/string
import hub/api_session_support
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls
import hub/openapi_card_calls.{type Agent, Agent}
import hub/question_support
import hub/support.{type Turn}
import questions
import rights
import sessions
import wisp.{type Request}
import wisp/simulate

pub fn answer_question(of: Operation) -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let claimed = fn() {
    let session = support.fresh("s")
    #(session, support.claimed(context, session))
  }
  let broken = broken.owner_fails(context, _)
  question_calls(of, Agent(context, "/api/v1/sessions/", claimed, broken))
}

/// A running turn with a question, and the path of its answer.
fn asked(agent: Agent, seconds: Int) -> #(String, Turn, String) {
  let #(session, turn) = agent.claimed()
  let draft = question_support.draft(seconds)
  let assert Ok(question) =
    questions.ask(
      agent.context.database,
      turn_id: turn.id,
      call_id: "c1",
      draft:,
    )
  #(session, turn, question.id)
}

fn path(agent: Agent, session: String, turn_id: String, id: String) -> String {
  agent.root <> session <> "/turns/" <> turn_id <> "/questions/" <> id
}

fn answer(path: String, text: String) -> Request {
  openapi_calls.post(path, "a", [#("answer", json.string(text))])
}

pub fn question_calls(of: Operation, agent: Agent) -> Nil {
  let context = agent.context
  let #(session, turn, id) = asked(agent, 600)
  let here = path(agent, session, turn.id, id)
  let request = answer(here, "December")
  let try = fn(context, status, request) {
    openapi_calls.expect(context, of, status, request)
  }
  let stored = try(context, 200, request)
  let #(late, late_turn, late_id) = asked(agent, 1)
  let late_request =
    answer(path(agent, late, late_turn.id, late_id), "November")
  process.sleep(1200)
  let expired = try(context, 409, late_request)
  assert string.contains(expired.1, "question_expired")
  let assert Ok(_) =
    sessions.fail_turn(
      context.turns,
      turn_id: late_turn.id,
      claim_number: 1,
      code: "broken",
    )
  let ended = try(context, 409, late_request)
  assert string.contains(ended.1, "turn_finished")
  let strangers = path(agent, support.fresh("s"), turn.id, id)
  openapi_calls.covered(of, [
    stored,
    expired,
    ended,
    try(context, 200, request),
    try(context, 409, answer(here, "November")),
    try(context, 401, openapi_calls.without_token(request)),
    try(context, 403, api_session_support.without_form_key(context, request)),
    try(context, 404, answer(strangers, "December")),
    try(context, 404, answer(path(agent, late, turn.id, id), "December")),
    try(context, 404, answer(path(agent, session, turn.id, "no"), "December")),
    try(context, 400, openapi_calls.raw(openapi_calls.post(here, "a", []), "{")),
    try(context, 413, answer(here, string.repeat("a", 200_000))),
    try(context, 415, simulate.string_body(request, "December")),
    // Without the required field of the schema.
    try(context, 422, openapi_calls.post(here, "a", [])),
    try(context, 422, answer(here, "  ")),
    try(context, 422, answer(path(agent, "a.b", turn.id, id), "December")),
    try(agent.broken(rights.Failed("synthetic")), 500, request),
    try(agent.broken(rights.TryAgain), 503, request),
  ])
}
