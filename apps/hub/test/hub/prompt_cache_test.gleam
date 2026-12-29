//// The prompt cache of the provider, from the configuration to the charge. The
//// provider speaks real HTTP on this computer and costs nothing.

import gleam/bytes_tree
import gleam/dict
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http/request.{type Request}
import gleam/http/response
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/context.{type Context, Context}
import hub/route_setting
import hub/support.{type Turn}
import mist
import models
import pog

/// A provider that answers every request with these token counts.
fn provider(counts: String) -> models.Provider {
  let port = process.new_subject()
  let body =
    "{\"model\":\""
    <> support.model
    <> "\",\"choices\":[{\"message\":{\"content\":\"ok\"}}],\"usage\":{"
    <> counts
    <> "}}"
  let assert Ok(_) =
    mist.new(fn(received: Request(mist.Connection)) {
      let assert Ok(_) = mist.read_body(received, 1_000_000)
      response.new(200)
      |> response.set_body(mist.Bytes(bytes_tree.from_string(body)))
    })
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let assert Ok(number) = process.receive(port, within: 5000)
  let assert Ok(provider) =
    models.openai_provider(
      url: "http://127.0.0.1:" <> int.to_string(number),
      key: "provider-key",
      timeout_ms: 20_000,
      effort: "",
      plan: [],
    )
  provider
}

/// A hub whose route has the prices of a cache: a tenth of the input price for
/// a read, a quarter more for a write.
fn caching_hub(database: pog.Connection, counts: String) -> Context {
  let context = support.hub(database, Some(provider(counts)))
  let settings =
    dict.from_list([
      #("KUMONREN_PROMPT_CACHE", "cache_control"),
      #("KUMONREN_CACHED_INPUT_PRICE", "100000"),
      #("KUMONREN_CACHE_WRITE_PRICE", "1250000"),
      #("KUMONREN_INPUT_PRICE", "1000000"),
    ])
  let assert Ok(route) =
    route_setting.read(
      fn(name) { dict.get(settings, name) |> option.from_result },
      context.route,
      input_tokens: context.input_tokens,
    )
  Context(..context, route:)
}

fn claimed(context: Context) -> Turn {
  support.claimed(context, support.fresh("s"))
}

fn ask(context: Context, turn: Turn, key: String) -> Nil {
  let body = support.model_body(support.model)
  let assert #(200, _) =
    support.call(context, turn, turn.token, "model-calls", key, body)
  Nil
}

/// What the one model request of a new turn was charged: its cost, the cached
/// and the written tokens.
fn charged(database: pog.Connection, counts: String) -> #(Int, Int, Int) {
  let context = caching_hub(database, counts)
  let turn = claimed(context)
  ask(context, turn, "model-1")
  let row = {
    use cost <- decode.field(0, decode.int)
    use cached <- decode.field(1, decode.int)
    use written <- decode.field(2, decode.int)
    decode.success(#(cost, cached, written))
  }
  let assert Ok(pog.Returned(rows: [charge], ..)) =
    pog.query(
      "select c.cost_micro, c.cached_input_tokens, c.cache_write_tokens
       from usage.charge c
       join usage.reservation r on r.request_id = c.request_id
       where r.turn_id = $1",
    )
    |> pog.parameter(pog.text(turn.id))
    |> pog.returning(row)
    |> pog.execute(database)
  charge
}

pub fn a_cached_call_is_charged_with_the_prices_of_the_cache_test() -> Nil {
  use database <- support.with_database
  let counts =
    "\"prompt_tokens\":1000,\"completion_tokens\":10,"
    <> "\"prompt_tokens_details\":{\"cached_tokens\":800},"
    <> "\"cache_creation_input_tokens\":100"
  // 100 x 1 + 800 x 0.1 + 100 x 1.25 + 10 x 2 microdollars.
  assert charged(database, counts) == #(325, 800, 100)
}

pub fn a_missing_cache_field_changes_nothing_test() -> Nil {
  use database <- support.with_database
  let counts = "\"prompt_tokens\":1000,\"completion_tokens\":10"
  // 1000 x 1 + 10 x 2 microdollars.
  assert charged(database, counts) == #(1020, 0, 0)
}

fn record(
  context: Context,
  turn: Turn,
  kind: String,
  extra: List(#(String, Json)),
) -> Nil {
  let event = json.object([#("kind", json.string(kind)), ..extra])
  let body = [#("events", json.preprocessed_array([event]))]
  let assert #(200, _) =
    support.call(context, turn, turn.token, "events", support.fresh("k"), body)
  Nil
}

fn working_copy(context: Context, turn: Turn) -> String {
  let body = [#("tools_bytes", json.int(0))]
  let assert #(200, copy) =
    support.call(context, turn, turn.token, "context", "context", body)
  copy
}

/// What the next request holds before its status line, byte for byte.
pub fn a_step_keeps_the_bytes_of_the_one_before_it_test() -> Nil {
  use database <- support.with_database
  let context =
    caching_hub(database, "\"prompt_tokens\":5,\"completion_tokens\":7")
  let turn = claimed(context)
  record(context, turn, "user", [#("text", json.string("task"))])
  let step = fn(key, text) {
    ask(context, turn, key)
    record(context, turn, "assistant", [
      #("text", json.string(text)),
      #("reasoning", json.string("")),
      #("tool_calls", json.preprocessed_array([])),
    ])
    working_copy(context, turn)
  }
  let first = step("model-1", "I read")
  let second = step("model-2", "I compare")
  let assert [kept, _] =
    string.split(first, ",{\"kind\":\"user\",\"text\":\"[status")
  assert string.starts_with(second, kept <> ",")
  assert list.length(string.split(second, "[status line")) == 2
}
