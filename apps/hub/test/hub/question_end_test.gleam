//// How a turn with a question ends: with its default, with Stop, and after a
//// restart of the hub or of the engine. One answer and one recorded cost.

import audit
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/context.{type Context, Context}
import hub/question_support
import hub/send_support
import hub/support.{type Turn}
import pog
import questions
import sessions

const final = "{\"state\":\"done\",\"replayed\":false}"

const final_again = "{\"state\":\"done\",\"replayed\":true}"

/// 100 input tokens at 1 and 10 output tokens at 2 microdollars.
const one_model_call = "\"settled_micro\":120,\"held_micro\":0"

const two_model_calls = "\"settled_micro\":240,\"held_micro\":0"

fn with_model(context: Context, sends: process.Subject(String)) -> Context {
  let provider = support.provider(sends, support.model, fn() { Nil })
  Context(..context, provider: Some(provider))
}

fn think(context: Context, turn: Turn, key: String) -> #(Int, String) {
  let body = support.model_body(support.model)
  support.call(context, turn, turn.token, "model-calls", key, body)
}

fn finish(context: Context, turn: Turn) -> #(Int, String) {
  support.call(context, turn, turn.token, "finish", "f", [
    #("answer", json.string("{\"text\":\"Here is the report.\"}")),
    #("private_draft", json.string("")),
  ])
}

fn events(database: pog.Connection, turn: Turn, kind: String) -> Int {
  let assert Ok(events) = audit.events(database, turn.id)
  list.count(events, fn(row) { row.event.kind == kind })
}

fn occurrences(text: String, part: String) -> Int {
  list.length(string.split(text, part)) - 1
}

pub fn a_lapsed_question_is_named_once_in_the_answer_test() -> Nil {
  use hub <- send_support.hub(Ok("delivered"))
  let context = hub.context
  let #(session, turn) = send_support.claimed(context)
  let draft = question_support.draft(1)
  let assert Ok(_) =
    questions.ask(hub.database, turn_id: turn.id, call_id: "c1", draft:)
  process.sleep(1200)
  let reply =
    question_support.ask(context, turn, "c1", question_support.arguments)
  assert string.contains(send_support.content(reply), "Nobody answered")
  assert finish(context, turn) == #(200, final)
  assert finish(context, turn) == #(200, final_again)
  let note = "came in time, so I went on with: November."
  let assert #(200, body) = support.read(context, session)
  assert occurrences(body, note) == 1
  let view = decode.at(["turn", "presentation", "original"], decode.string)
  assert json.parse(body, decode.at(["messages"], decode.list(view)))
    == Ok(["{\"text\":\"Here is the report.\"}"])
  assert string.contains(body, "\"kind\":\"unanswered\"")
  assert string.contains(body, "Here is the report.")
  let answer = decode.at(["turn", "answer"], decode.string)
  let assert Ok([answer]) =
    json.parse(body, decode.at(["messages"], decode.list(answer)))
  assert support.text_of(answer, "text")
    == "No answer to \"Which month?\" " <> note <> "\n\nHere is the report."
}

pub fn stop_while_a_question_waits_ends_the_turn_once_test() -> Nil {
  use hub <- send_support.hub(Ok("delivered"))
  let sends = process.new_subject()
  let context = with_model(hub.context, sends)
  let #(session, turn) = send_support.claimed(context)
  let assert #(200, _) = think(context, turn, "m-1")
  question_support.waits(context, turn, question_support.arguments)
  let assert Some(id) = question_support.card(context, session)
  let assert Ok(sessions.StoppedNow) = stop(context, session, turn)
  let _ = stop(context, session, turn)
  assert support.states(context, session) == [sessions.Stopped]
  assert events(hub.database, turn, "turn.stopped") == 1
  let #(status, _) =
    question_support.answer(context, session, turn.id, id, "December")
  assert status == 409
  assert events(hub.database, turn, "question.answered") == 0
  assert question_support.card(context, session) == None
  let assert #(200, body) = support.read(context, session)
  assert string.contains(body, one_model_call)
  assert support.count(sends) == 1
}

fn stop(
  context: Context,
  session: String,
  turn: Turn,
) -> Result(sessions.StopOutcome, sessions.Refusal) {
  sessions.stop_turn(context.turns, session_id: session, turn_id: turn.id)
}

pub fn after_a_restart_of_the_hub_the_answer_ends_the_turn_once_test() -> Nil {
  use hub <- send_support.hub(Ok("delivered"))
  let sends = process.new_subject()
  let context = with_model(hub.context, sends)
  let #(session, turn) = send_support.claimed(context)
  let assert #(200, first) = think(context, turn, "m-1")
  question_support.waits(context, turn, question_support.arguments)
  let assert Some(id) = question_support.card(context, session)
  let restarted =
    Context(..support.hub(hub.database, None), send: context.send)
    |> with_model(sends)
  assert question_support.card(restarted, session) == Some(id)
  assert question_support.answer(restarted, session, turn.id, id, "December")
    == #(200, "{\"state\":\"answered\",\"replayed\":false}")
  assert question_support.answer(restarted, session, turn.id, id, "December")
    == #(200, "{\"state\":\"answered\",\"replayed\":true}")
  let next = send_support.resume(restarted, session)
  assert think(restarted, next, "m-1") == #(200, first)
  let reply =
    question_support.ask(restarted, next, "c1", question_support.arguments)
  assert string.contains(send_support.content(reply), "December")
  let assert #(200, _) = think(restarted, next, "m-2")
  assert finish(restarted, next) == #(200, final)
  assert finish(restarted, next) == #(200, final_again)
  let assert #(200, body) = support.read(restarted, session)
  assert occurrences(body, "Here is the report.") == 1
  assert string.contains(body, two_model_calls)
  assert support.count(sends) == 2
  assert events(hub.database, turn, "turn.done") == 1
}

/// The engine died after the hub stored the question and before it asked to
/// wait. The next one makes the same calls.
pub fn a_restarted_engine_asks_once_and_pays_once_test() -> Nil {
  use hub <- send_support.hub(Ok("delivered"))
  let sends = process.new_subject()
  let context = with_model(hub.context, sends)
  let short = Context(..context, claim_seconds: 1)
  let #(session, died) = send_support.claimed(short)
  let assert #(200, first) = think(short, died, "m-1")
  let arguments = question_support.arguments
  assert question_support.ask(short, died, "c1", arguments)
    == send_support.waiting
  let assert Some(id) = question_support.card_of_open(hub.database, died.id)
  process.sleep(1200)
  let next = send_support.resume(context, session)
  assert next.id == died.id
  assert think(context, next, "m-1") == #(200, first)
  assert question_support.ask(context, next, "c1", arguments)
    == send_support.waiting
  assert question_support.card_of_open(hub.database, next.id) == Some(id)
  let assert #(200, _) = send_support.wait(context, next)
  assert question_support.answer(context, session, next.id, id, "December")
    == #(200, "{\"state\":\"answered\",\"replayed\":false}")
  let last = send_support.resume(context, session)
  let reply = question_support.ask(context, last, "c1", arguments)
  assert string.contains(send_support.content(reply), "December")
  assert finish(context, last) == #(200, final)
  let assert #(200, body) = support.read(context, session)
  assert string.contains(body, one_model_call)
  assert support.count(sends) == 1
  assert events(hub.database, next, "question.asked") == 1
  assert events(hub.database, next, "turn.done") == 1
}
