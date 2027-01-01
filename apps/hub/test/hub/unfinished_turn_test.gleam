//// A turn that failed or was stopped stays part of its conversation: the next
//// one gets the words of the person and what the agent had started to do.

import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string
import history
import hub/context.{type Context, Context}
import hub/history_wire
import hub/support.{type Turn}
import sessions

fn with_personal(run: fn(Context) -> Nil) -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  run(support.in_sandbox(context, support.fresh("sandbox")))
}

fn ask(context: Context, session: String, question: String) -> Turn {
  let request =
    support.post(
      "/api/v1/sessions/" <> session <> "/messages",
      support.access_token,
      support.fresh("key"),
      [#("text", json.string(question))],
    )
  let assert #(202, _) = support.send(context, request)
  let #(claim_key, body) = support.claim_until(context, question, 1000)
  let turn =
    support.Turn(
      id: support.text_of(body, "turn_id"),
      token: support.text_of(body, "token"),
      claim_key:,
    )
  record(context, turn, "opening", [
    history.System("rules"),
    history.User(question),
  ])
  turn
}

fn record(
  context: Context,
  turn: Turn,
  key: String,
  messages: List(history.Message),
) -> Nil {
  events(context, turn, key, history_wire.messages(messages))
}

fn events(context: Context, turn: Turn, key: String, batch: json.Json) -> Nil {
  let assert #(200, _) =
    support.call(context, turn, turn.token, "events", key, [#("events", batch)])
  Nil
}

fn started(context: Context, turn: Turn, call: String) -> Nil {
  let mark =
    json.object([
      #("kind", json.string("started")),
      #("call_id", json.string(call)),
    ])
  events(context, turn, "start-" <> call, json.preprocessed_array([mark]))
}

/// The messages of the next model request of this turn.
fn prepare(context: Context, turn: Turn) -> List(history.Message) {
  let assert #(200, body) =
    support.call(context, turn, turn.token, "context", "context", [
      #("tools_bytes", json.int(100)),
    ])
  let decoder = decode.list(history_wire.event_decoder())
  let assert Ok(entries) = json.parse(body, decode.at(["messages"], decoder))
  list.filter_map(entries, fn(event) {
    case event {
      history.Said(message) -> Ok(message)
      history.Compacted(_) | history.CallStarted(_) | history.CallHeld(_) ->
        Error(Nil)
    }
  })
}

fn reply(message: history.Message) -> String {
  let assert history.ModelReply(text, "", []) = message
  text
}

fn call(id: String, name: String, arguments: String) -> history.ToolCall {
  history.ToolCall(id, name, arguments)
}

pub fn the_turn_after_a_failed_one_knows_the_task_and_the_steps_test() -> Nil {
  use context <- with_personal
  let session = support.fresh("failed")
  let question = "Move the shop of " <> session <> ", never touch billing"
  let first = ask(context, session, question)
  record(context, first, "model", [
    history.ModelReply("Copying first.", "", [
      call("a", "bash", "{\"command\":\"cp -r shop new\"}"),
    ]),
  ])
  started(context, first, "a")
  record(context, first, "result", [
    history.ToolResult("a", "SECRET OUTPUT", None),
  ])
  record(context, first, "model-2", [
    history.ModelReply("", "", [
      call("b", "bash", "{\"command\":\"./deploy.sh\"}"),
    ]),
  ])
  started(context, first, "b")
  assert sessions.fail_turn(
      context.turns,
      first.id,
      1,
      "turn_request_limit_reached",
    )
    == Ok(sessions.TurnFailed)

  let next = ask(context, session, "continue " <> session)
  let assert [
    history.System("rules"),
    history.User(asked),
    told,
    history.User(_),
  ] = prepare(context, next)
  assert asked == question
  let told = reply(told)
  assert string.contains(told, "turn_request_limit_reached")
  assert string.contains(
    told,
    "- bash {\"command\":\"cp -r shop new\"}: answered, the result is not shown and may be a refusal or an error",
  )
  assert string.contains(
    told,
    "- bash {\"command\":\"./deploy.sh\"}: no result, it may or may not have run",
  )
  // Neither what the model wrote nor a result: the agent can look again.
  assert !string.contains(told, "Copying first.")
  assert !string.contains(told, "SECRET OUTPUT")
}

pub fn the_turn_after_a_stopped_one_is_told_that_the_person_stopped_it_test() -> Nil {
  use context <- with_personal
  let session = support.fresh("stopped")
  let question = "Delete the old logs of " <> session
  let first = ask(context, session, question)
  let assert Ok(_) = sessions.stop_turn(context.turns, session, first.id)
  assert sessions.confirm_stop(context.turns, first.id, 1)
    == Ok(sessions.StopConfirmed)

  let next = ask(context, session, "what now " <> session)
  let assert [_, history.User(asked), told, _] = prepare(context, next)
  assert asked == question
  assert string.contains(reply(told), "it was stopped")
  assert !string.contains(reply(told), "Calls it made")
}

/// A message that no model can take must not come back with every later one.
pub fn a_message_too_large_for_the_model_comes_back_cut_test() -> Nil {
  use context <- with_personal
  let session = support.fresh("large")
  let question = session <> " " <> string.repeat("long ", 2000)
  let first = ask(context, session, question)
  assert sessions.fail_turn(context.turns, first.id, 1, "context_too_large")
    == Ok(sessions.TurnFailed)

  let next = ask(context, session, "shorter " <> session)
  let assert [_, history.User(asked), told, _] = prepare(context, next)
  assert string.starts_with(asked, session)
  assert string.length(asked) < 2200
  assert string.contains(reply(told), "context_too_large")
}

/// The mark that a call started decides, not what a tool chose to print.
pub fn a_call_is_told_by_what_is_known_of_it_test() -> Nil {
  use context <- with_personal
  let session = support.fresh("statuses")
  let first = ask(context, session, "Run " <> session)
  let calls =
    list.map(
      ["tests", "deploy", "mail", "paid", "task", "send", "never"],
      fn(name) { call(name, name, "{}") },
    )
  record(context, first, "model", [history.ModelReply("", "", calls)])
  started(context, first, "tests")
  record(context, first, "tests", [
    history.ToolResult("tests", "Skipped: 2 tests, 40 passed", None),
  ])
  started(context, first, "deploy")
  record(context, first, "deploy", [
    history.ToolResult("deploy", "прервано", None),
  ])
  started(context, first, "mail")
  record(context, first, "mail", [
    history.ToolResult("mail", "not sent: the person denied this call", None),
  ])
  started(context, first, "paid")
  record(context, first, "paid", [
    history.ToolResult("paid", "not sent: the budget is used up", None),
  ])
  started(context, first, "task")
  record(context, first, "task", [
    history.ToolResult("task", "not done: the task was not found", None),
  ])
  started(context, first, "send")
  record(context, first, "send", [
    history.ToolResult(
      "send",
      "outcome unknown: the hub did not answer, so it may or may not have been done. Check what happened before you make a new call",
      None,
    ),
  ])
  record(context, first, "never", [
    history.ToolResult("never", "прервано", None),
  ])
  let assert Ok(_) = sessions.stop_turn(context.turns, session, first.id)
  assert sessions.confirm_stop(context.turns, first.id, 1)
    == Ok(sessions.StopConfirmed)

  let next = ask(context, session, "go on " <> session)
  let assert [_, _, told, _] = prepare(context, next)
  assert string.ends_with(
    reply(told),
    "- tests {}: answered, the result is not shown and may be a refusal or an error\n"
      <> "- deploy {}: no result, it may or may not have run\n"
      <> "- mail {}: did not run, the person denied it\n"
      <> "- paid {}: answered, the result is not shown and may be a refusal or an error\n"
      <> "- task {}: answered, the result is not shown and may be a refusal or an error\n"
      <> "- send {}: no result, it may or may not have run\n"
      <> "- never {}: did not run",
  )
}

/// A small window must still take the next message.
pub fn a_stopped_long_message_and_a_long_list_of_calls_fit_a_small_window_test() -> Nil {
  use context <- with_personal
  let context = Context(..context, input_tokens: 4000)
  let session = support.fresh("small")
  let first = ask(context, session, session <> string.repeat(" long", 3000))
  let calls =
    list.repeat(Nil, 40)
    |> list.index_map(fn(_, number) {
      call(
        "c" <> int.to_string(number),
        "bash",
        "{\"command\":\"" <> string.repeat("x", 300) <> "\"}",
      )
    })
  record(context, first, "model", [history.ModelReply("", "", calls)])
  assert sessions.fail_turn(context.turns, first.id, 1, "model_no_answer")
    == Ok(sessions.TurnFailed)

  let next = ask(context, session, "shorter " <> session)
  let assert [_, history.User(asked), told, _] = prepare(context, next)
  assert string.starts_with(asked, session)
  assert string.length(asked) < 1100
  assert string.length(reply(told)) < 900
  assert string.contains(reply(told), "earlier calls are not listed")
}
