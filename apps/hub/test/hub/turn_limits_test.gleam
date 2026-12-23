//// The hub holds the limits of a turn, and the engine cannot raise them.

import gleam/erlang/process
import gleam/json.{type Json}
import gleam/list
import gleam/option.{Some}
import hub/context.{type Context, Context}
import hub/support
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

pub fn a_turn_without_requests_left_calls_no_provider_test() {
  let sends = process.new_subject()
  let provider = support.provider(sends, support.model, fn() { Nil })
  let context =
    Context(
      ..support.hub(support.database(), Some(provider)),
      turn_request_limit: 2,
    )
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

pub fn a_turn_without_money_left_calls_no_provider_test() {
  let sends = process.new_subject()
  let provider = support.provider(sends, support.model, fn() { Nil })
  let context =
    Context(
      ..support.hub(support.database(), Some(provider)),
      turn_limit_micro: maximum_micro,
    )
  let turn = claimed(context, support.fresh("s"))
  let assert #(200, _) = ask(context, turn, messages, [])
  assert support.count(sends) == 1
  assert ask(context, turn, messages, []) == no_money_left
  assert support.count(sends) == 0
}

pub fn the_engine_cannot_raise_a_limit_test() {
  let sends = process.new_subject()
  let provider = support.provider(sends, support.model, fn() { Nil })
  use database <- support.with_database
  let hub = support.hub(database, Some(provider))
  use #(context, refused) <- list.each([
    #(Context(..hub, turn_request_limit: 1), no_requests_left),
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
