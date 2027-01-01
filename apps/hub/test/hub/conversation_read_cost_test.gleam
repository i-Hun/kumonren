//// An open page reads its conversation again at each step of a turn, so a long
//// one must not cost more statements than a short one.

import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/context.{type Context}
import hub/delegation_support as turns
import hub/send_record
import hub/statement_counter
import hub/support
import pog

/// A turn with a tool call of this name whose answer tells of a question that
/// nobody answered and of a plan that a person allowed.
fn done(context: Context, session: String, name: String) -> Nil {
  let question = support.fresh("Question")
  let assert Ok(_) =
    context.accept_message(session, question, question, "local")
  let turn = turns.take(context, question).0
  let event = fn(kind, fields) {
    json.object([#("kind", json.string(kind)), ..fields])
  }
  let call =
    json.object([
      #("id", json.string("c")),
      #("name", json.string("tool-" <> name)),
      #("arguments", json.string("{}")),
    ])
  let events = [
    event("assistant", [
      #("text", json.string("")),
      #("tool_calls", json.preprocessed_array([call])),
    ]),
    event("started", [#("call_id", json.string("c"))]),
    event("tool_result", [
      #("call_id", json.string("c")),
      #("content", json.string("result-" <> name)),
    ]),
  ]
  let assert #(200, _) =
    support.call(context, turn, turn.token, "events", "e", [
      #("events", json.preprocessed_array(events)),
    ])
  facts(context.database, turn.id, name)
  turns.finish(context, turn, "answer-" <> name)
}

fn facts(database: pog.Connection, turn: String, name: String) -> Nil {
  use statement <- list.each([
    "insert into questions.question
       (question_id, turn_id, text, options, fallback, expires_at, lapsed_at)
     select $1, $1, 'question-' || $2, '{a,b}', 'a', now() + interval '1 day',
       now() where $3 <> ''",
    "insert into mcp_calls.step
       (turn_id, list_id, number, digest, wanted, tool, done_at, found)
     select $1, 'plan', 1, 'd', '{}', 'planned-' || $2, now(), '' where $3 <> ''",
    "insert into approvals.request
       (request_id, turn_id, tool, arguments, action_digest, approvers, state,
        decided_by, decided_at, expires_at)
     select $3, $1, 'call_tools', '{}', 'd', '{local}', 'used', 'local', now(),
       now() + interval '1 day' where $2 <> ''",
  ])
  let assert Ok(_) =
    pog.query(statement)
    |> pog.parameter(pog.text(turn))
    |> pog.parameter(pog.text(name))
    |> pog.parameter(pog.text(send_record.request_id(turn, "plan")))
    |> pog.execute(database)
  Nil
}

pub fn a_long_conversation_costs_no_more_statements_test() -> Nil {
  use database, heard <- statement_counter.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let session = support.fresh("s")
  let read = fn() {
    let assert #(#(200, body), statements) =
      statement_counter.capture(heard, fn() { support.read(context, session) })
    // The hub reads the providers every few seconds, whoever asks for what.
    let own =
      list.filter(statements, fn(statement) {
        !string.contains(statement, "models.provider")
      })
    #(body, list.length(own))
  }
  list.each(["1", "2"], done(context, session, _))
  // The first read of an hour is recorded.
  let _ = read()
  let #(_, short) = read()
  let names = ["3", "4", "5", "6", "7", "8", "9"]
  list.each(names, done(context, session, _))
  let #(body, long) = read()
  assert long == short
  // Each turn keeps its own steps and notes.
  let assert [_, ..turns] = string.split(body, "\"sequence\":")
  assert list.length(turns) == 9
  use #(turn, name) <- list.each(list.zip(turns, ["1", "2", ..names]))
  use own <- list.each(["tool-", "result-", "question-"])
  assert list.length(string.split(turn, own)) > 1
  assert list.all(string.split(turn, own) |> list.drop(1), string.starts_with(
    _,
    name,
  ))
}
