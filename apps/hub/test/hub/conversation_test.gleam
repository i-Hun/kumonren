//// The public working copy is the message list of the engine's model request.

import gleam/dynamic/decode
import gleam/json
import gleam/option.{Some}
import gleam/string
import history
import hub/context.{type Context, Context}
import hub/history_wire
import hub/support.{type Turn}
import sessions

fn personal() -> Context {
  Context(
    ..support.hub(support.database(), option.None),
    sandbox: Some(context.Sandbox("http://launcher", "local", "test")),
  )
}

fn ask(ctx: Context, session: String, question: String) -> Turn {
  let request =
    support.post(
      "/api/v1/sessions/" <> session <> "/messages",
      support.access_token,
      support.fresh("key"),
      [#("text", json.string(question))],
    )
  let assert #(202, _) = support.send(ctx, request)
  let #(claim_key, body) = support.claim_until(ctx, question, 1000)
  let turn =
    support.Turn(
      id: support.text_of(body, "turn_id"),
      token: support.text_of(body, "token"),
      claim_key:,
    )
  let opening =
    history_wire.messages([history.System("rules"), history.User(question)])
  let assert #(200, _) =
    support.call(ctx, turn, turn.token, "events", "opening", [
      #("events", opening),
    ])
  turn
}

fn finish(ctx: Context, turn: Turn, text: String) {
  let answer = json.object([#("text", json.string(text))]) |> json.to_string
  let assert #(200, _) =
    support.call(ctx, turn, turn.token, "finish", "end", [
      #("answer", json.string(answer)),
      #("private_draft", json.string("not for the model")),
    ])
}

fn prepare(ctx: Context, turn: Turn) -> String {
  let assert #(200, body) =
    support.call(ctx, turn, turn.token, "context", "context", [
      #("tools_bytes", json.int(100)),
    ])
  body
}

fn messages(body: String, field: String) {
  let decoder = decode.list(history_wire.event_decoder())
  let assert Ok(messages) = json.parse(body, decode.at([field], decoder))
  messages
}

pub fn second_model_request_sees_the_first_question_and_answer_test() {
  let ctx = personal()
  let session = support.fresh("dialog")
  let question = "Remember the colour of " <> session
  let follow_up = "Which colour was " <> session <> "?"
  let first = ask(ctx, session, question)
  finish(ctx, first, "Blue")
  let second = ask(ctx, session, follow_up)
  let assert #(200, journal) =
    support.call(ctx, second, second.token, "history", "read", [])
  assert messages(journal, "entries")
    == [
      history.Said(history.System("rules")),
      history.Said(history.User(follow_up)),
    ]
  assert messages(prepare(ctx, second), "messages")
    == [
      history.Said(history.System("rules")),
      history.Said(history.User(question)),
      history.Said(history.ModelReply("Blue", "", [])),
      history.Said(history.User(follow_up)),
    ]
}

fn summarize(ctx: Context, turn: Turn, through: Int, text: String) {
  let event =
    json.object([
      #("kind", json.string("summary")),
      #("through", json.int(through)),
      #("text", json.string(text)),
    ])
  support.call(ctx, turn, turn.token, "events", "summary", [
    #("events", json.preprocessed_array([event])),
  ])
}

pub fn a_paid_session_summary_survives_the_next_turn_test() {
  let ctx = Context(..personal(), input_tokens: 3000)
  let session = support.fresh("summary")
  let first = ask(ctx, session, "Read " <> session)
  let answer = string.repeat("blue ", 460)
  finish(ctx, first, answer)
  let question = string.repeat("why ", 180) <> session
  let second = ask(ctx, session, question)
  let plan = prepare(ctx, second)
  assert support.text_of(plan, "state") == "summarize"
  assert messages(plan, "source")
    == [
      history.Said(history.User("Read " <> session)),
      history.Said(history.ModelReply(answer, "", [])),
    ]
  let assert Ok(through) = json.parse(plan, decode.at(["through"], decode.int))
  assert summarize(ctx, second, -2, "skip the task").0 == 409
  assert summarize(ctx, second, through, "Blue").0 == 200
  assert summarize(ctx, second, through, "Blue").0 == 200
  assert summarize(ctx, second, through, "changed").0 == 409
  assert support.text_of(prepare(ctx, second), "state") == "ready"
  finish(ctx, second, "Because")
  let third = ask(ctx, session, "Again " <> session)
  let ready = prepare(ctx, third)
  assert support.text_of(ready, "state") == "ready"
  assert messages(ready, "messages")
    == [
      history.Said(history.System("rules")),
      history.Said(history.User("Summary of the earlier work:\nBlue")),
      history.Said(history.User(question)),
      history.Said(history.ModelReply("Because", "", [])),
      history.Said(history.User("Again " <> session)),
    ]
}

pub fn only_checked_answers_cross_turns_test() {
  let ctx = personal()
  let session = support.fresh("private")
  let partial = fn(question) {
    let turn = ask(ctx, session, question <> session)
    let work =
      history_wire.messages([
        history.ModelReply("partial", "thinking", [
          history.ToolCall("a", "read", "{}"),
        ]),
        history.ToolResult("a", "private result"),
      ])
    let assert #(200, _) =
      support.call(ctx, turn, turn.token, "events", "work", [
        #("events", work),
      ])
    turn
  }
  let failed = partial("fail")
  let assert #(200, _) =
    support.call(ctx, failed, failed.token, "fail", "end", [
      #("code", json.string("failed")),
    ])
  let stopped = partial("stop")
  let assert Ok(sessions.StopAsked) =
    sessions.stop_turn(ctx.turns, session, stopped.id)
  let assert Ok(sessions.StopConfirmed) =
    sessions.confirm_stop(ctx.turns, stopped.id, 1)
  finish(ctx, partial("done"), "Public")
  let last = ask(ctx, session, "continue" <> session)
  assert messages(prepare(ctx, last), "messages")
    == [
      history.Said(history.System("rules")),
      history.Said(history.User("done" <> session)),
      history.Said(history.ModelReply("Public", "", [])),
      history.Said(history.User("continue" <> session)),
    ]
}
