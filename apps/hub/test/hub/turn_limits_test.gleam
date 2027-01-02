//// The hub holds the limits of a turn, and the engine cannot raise them.

import gleam/erlang/process
import gleam/json.{type Json}
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/context.{type Context, Context}
import hub/model_setting
import hub/support
import models
import sessions

const messages = "{\"messages\":[]}"

/// One call at its maximum: two input bytes and 1024 spare tokens at 1, 1000
/// output tokens at 2 microdollars.
const maximum_micro = 3039

const no_requests_left = #(409, "{\"error\":\"turn_request_limit_reached\"}")

const no_money_left = #(409, "{\"error\":\"turn_limit_reached\"}")

type Turn {
  Turn(id: String, token: String)
}

fn claimed(context: Context, session: String) -> Turn {
  let #(_, body) = support.open_and_claim(context, session)
  Turn(
    id: support.text_of(body, "turn_id"),
    token: support.text_of(body, "token"),
  )
}

fn call(
  context: Context,
  turn: Turn,
  action: String,
  body: List(#(String, Json)),
) -> #(Int, String) {
  let path = "/internal/v1/turns/" <> turn.id <> "/" <> action
  support.send(
    context,
    support.post(path, turn.token, support.fresh("k"), body),
  )
}

fn ask(
  context: Context,
  turn: Turn,
  input: String,
  extra: List(#(String, Json)),
) -> #(Int, String) {
  call(context, turn, "model-calls", [
    #("model", json.string(support.model)),
    #("input", json.string(input)),
    ..extra
  ])
}

pub fn a_turn_without_requests_left_calls_no_provider_test() -> Nil {
  let sends = process.new_subject()
  let provider = support.provider(sends, support.model, fn() { Nil })
  use database <- support.with_database
  let context =
    Context(..support.hub(database, Some(provider)), turn_request_limit: 2)
  let session = support.fresh("s")
  let turn = claimed(context, session)
  let assert #(200, _) = ask(context, turn, messages, [])
  let assert #(200, _) = ask(context, turn, messages, [])
  assert support.count(sends) == 2
  assert ask(context, turn, messages, []) == no_requests_left
  assert support.count(sends) == 0

  // Another turn has its own requests.
  let other = claimed(context, support.fresh("s"))
  let assert #(200, _) = ask(context, other, messages, [])

  // The engine ends the turn with the code that it got.
  let assert #(200, _) =
    call(context, turn, "fail", [
      #("code", json.string("turn_request_limit_reached")),
    ])
  assert support.states(context, session)
    == [sessions.Failed("turn_request_limit_reached")]
}

pub fn a_turn_without_money_left_calls_no_provider_test() -> Nil {
  let sends = process.new_subject()
  let provider = support.provider(sends, support.model, fn() { Nil })
  use database <- support.with_database
  let context =
    Context(
      ..support.hub(database, Some(provider)),
      turn_limit_micro: maximum_micro,
    )
  let turn = claimed(context, support.fresh("s"))
  let assert #(200, _) = ask(context, turn, messages, [])
  assert support.count(sends) == 1
  assert ask(context, turn, messages, []) == no_money_left
  assert support.count(sends) == 0
}

pub fn the_engine_cannot_raise_a_limit_test() -> Nil {
  let sends = process.new_subject()
  let provider = support.provider(sends, support.model, fn() { Nil })
  use database <- support.with_database
  let hub = support.hub(database, Some(provider))
  use #(context, refused) <- list.each([
    #(Context(..hub, turn_request_limit: 1), no_requests_left),
    #(
      Context(
        ..hub,
        turn_limit_micro: model_setting.no_turn_limit,
        turn_request_limit: 1,
      ),
      no_requests_left,
    ),
    #(Context(..hub, turn_limit_micro: maximum_micro), no_money_left),
  ])
  let turn = claimed(context, support.fresh("s"))
  let assert #(200, _) = ask(context, turn, messages, [])
  assert support.count(sends) == 1

  let raised = [
    #("turn_request_limit", json.int(1000)),
    #("turn_limit_micro", json.int(1_000_000_000)),
  ]
  assert ask(context, turn, messages, raised) == refused
  // The input takes only messages and tools.
  let input =
    json.object([#("messages", json.preprocessed_array([])), ..raised])
    |> json.to_string
  assert ask(context, turn, input, [])
    == #(422, "{\"error\":\"invalid_input\"}")
  assert support.count(sends) == 0
}

fn record(
  context: Context,
  turn: Turn,
  kind: String,
  extra: List(#(String, Json)),
) -> Nil {
  let event = json.object([#("kind", json.string(kind)), ..extra])
  let events = json.preprocessed_array([event])
  let assert #(200, _) = call(context, turn, "events", [#("events", events)])
  Nil
}

fn working_copy(context: Context, turn: Turn, tools_bytes: Int) -> String {
  let body = [#("tools_bytes", json.int(tools_bytes))]
  let assert #(200, copy) = call(context, turn, "context", body)
  copy
}

pub fn the_model_reads_what_is_left_of_its_turn_test() -> Nil {
  // The first attempt of the second request is refused, and the hub sends it
  // again under the next id.
  let provider =
    models.provider(fn(request) {
      case string.ends_with(request.request_id, "/model-2") {
        True ->
          Error(
            models.Interrupted(models.Refused(
              status: 429,
              wait: models.NotAsked,
            )),
          )
        False ->
          Ok(models.Answer(
            model: support.model,
            output: "synthetic output",
            input_tokens: 100,
            output_tokens: 10,
            cached_input_tokens: 0,
            cache_write_tokens: 0,
          ))
      }
    })
  use database <- support.with_database
  let context =
    Context(
      ..support.hub(database, Some(provider)),
      turn_request_limit: 9,
      input_tokens: 8192,
    )
  let turn = claimed(context, support.fresh("s"))
  record(context, turn, "user", [#("text", json.string("task"))])
  // Nothing is used yet.
  assert !string.contains(working_copy(context, turn, 0), "status line")

  let ask_model = fn(key) {
    let path = "/internal/v1/turns/" <> turn.id <> "/model-calls"
    let body = [
      #("model", json.string(support.model)),
      #("input", json.string(messages)),
    ]
    let assert #(200, _) =
      support.send(context, support.post(path, turn.token, key, body))
    Nil
  }
  ask_model("model-1")
  record(context, turn, "assistant", [
    #("text", json.string("I read")),
    #("reasoning", json.string("")),
    #("tool_calls", json.preprocessed_array([])),
  ])
  let copy = working_copy(context, turn, 0)
  assert string.contains(copy, "Model requests: 1 of 9 used.")
  // The line is the last message, and the engine is told of it.
  assert string.contains(copy, "without your answer.\"}],\"status_line\":true")

  // The answer of the second request is saved, but its engine is gone. The next
  // engine must send the same input, or the hub refuses the repeat.
  ask_model("model-2")
  assert working_copy(context, turn, 0) == copy
  // The line is no part of the history.
  let assert #(200, journal) = call(context, turn, "history", [])
  assert !string.contains(journal, "status line")
  // Without room for the line the request goes without it.
  assert !string.contains(working_copy(context, turn, 7900), "status line")
  assert string.contains(copy, " used. Cost: 1% of the turn limit. Context: ")
  // A turn without a money limit reads of none.
  let free = Context(..context, turn_limit_micro: model_setting.no_turn_limit)
  let copy = working_copy(free, turn, 0)
  assert string.contains(copy, "Model requests: 1 of 9 used. Context: ")
  assert string.contains(copy, "When the requests reach the limit, the turn")
  assert !string.contains(copy, "ost")
}
