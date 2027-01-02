//// A tool turn in each format that a provider has of its own: what the hub
//// sends in the second step, and that the reasoning of the first one stands in
//// it. The provider speaks real HTTP on this computer and costs nothing.

import agent_loop
import gleam/bit_array
import gleam/bytes_tree
import gleam/dict
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/http/request.{type Request}
import gleam/http/response
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import history
import hub/context.{type Context, Context}
import hub/history_wire
import hub/provider_setting
import hub/support.{type Turn}
import mist
import models
import pog

const messages = [
  "{\"type\":\"message_start\",\"message\":{\"id\":\"msg_01\",\"type\":\"message\",\"role\":\"assistant\",\"model\":\"synthetic-model\",\"content\":[],\"stop_reason\":null,\"usage\":{\"input_tokens\":100,\"cache_creation_input_tokens\":200,\"cache_read_input_tokens\":700,\"output_tokens\":1}}}",
  "{\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"thinking\",\"thinking\":\"\",\"signature\":\"\"}}",
  "{\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"signature_delta\",\"signature\":\"EqQBCg==\"}}",
  "{\"type\":\"content_block_stop\",\"index\":0}",
  "{\"type\":\"content_block_start\",\"index\":1,\"content_block\":{\"type\":\"tool_use\",\"id\":\"call_N\",\"name\":\"atlas_read\",\"input\":{}}}",
  "{\"type\":\"content_block_delta\",\"index\":1,\"delta\":{\"type\":\"input_json_delta\",\"partial_json\":\"{\\\"report\\\":\\\"a\\\"}\"}}",
  "{\"type\":\"content_block_stop\",\"index\":1}",
  "{\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"tool_use\",\"stop_sequence\":null},\"usage\":{\"output_tokens\":10}}",
  "{\"type\":\"message_stop\"}",
]

const responses = [
  "{\"type\":\"response.created\",\"sequence_number\":0,\"response\":{\"id\":\"resp_1\",\"status\":\"in_progress\",\"model\":\"synthetic-model\",\"output\":[]}}",
  "{\"type\":\"response.output_item.done\",\"sequence_number\":1,\"output_index\":0,\"item\":{\"id\":\"rs_1\",\"type\":\"reasoning\",\"summary\":[],\"encrypted_content\":\"EqQBCg==\"}}",
  "{\"type\":\"response.output_item.done\",\"sequence_number\":2,\"output_index\":1,\"item\":{\"id\":\"fc_1\",\"type\":\"function_call\",\"status\":\"completed\",\"call_id\":\"call_N\",\"name\":\"atlas_read\",\"arguments\":\"{\\\"report\\\":\\\"a\\\"}\"}}",
  "{\"type\":\"response.completed\",\"sequence_number\":3,\"response\":{\"id\":\"resp_1\",\"status\":\"completed\",\"model\":\"synthetic-model\",\"output\":[],\"usage\":{\"input_tokens\":1000,\"input_tokens_details\":{\"cached_tokens\":700,\"cache_write_tokens\":200},\"output_tokens\":10}}}",
]

/// Answers every request with these events; the calls are numbered.
fn serve(sent: Subject(String), events: List(String)) -> String {
  let port = process.new_subject()
  let assert Ok(_) =
    mist.new(fn(received: Request(mist.Connection)) {
      let assert Ok(read) = mist.read_body(received, 1_000_000)
      let assert Ok(body) = bit_array.to_string(read.body)
      process.send(sent, body)
      let number = list.length(string.split(body, "call_")) |> int.to_string
      let text =
        list.map(events, fn(event) { "data: " <> event <> "\n\n" })
        |> string.concat
        |> string.replace("call_N", "call_" <> number)
      response.new(200)
      |> response.set_header("content-type", "text/event-stream")
      |> response.set_body(mist.Bytes(bytes_tree.from_string(text)))
    })
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let assert Ok(number) = process.receive(port, within: 5000)
  "http://127.0.0.1:" <> int.to_string(number) <> "/v1"
}

fn hub(database: pog.Connection, format: String, url: String) -> Context {
  let settings =
    dict.from_list([
      #("KUMONREN_MODEL_URL", url),
      #("KUMONREN_MODEL_KEY", "provider-key"),
      #("KUMONREN_MODEL_FORMAT", format),
    ])
  let get = fn(name) { dict.get(settings, name) |> option.from_result }
  let assert Ok(#(provider, _, _)) = provider_setting.read(get, [], 20)
  let context = support.hub(database, Some(provider))
  let assert Ok(route) =
    models.caching(context.route, 100_000, 1_250_000, format == "anthropic")
  Context(..context, route:)
}

fn record(context: Context, turn: Turn, rows: List(history.Message)) -> Nil {
  let assert #(200, _) =
    support.call(context, turn, turn.token, "events", support.fresh("row"), [
      #("events", history_wire.messages(rows)),
    ])
  Nil
}

/// The working copy of the turn, as the engine sends it back.
fn prepared(context: Context, turn: Turn) -> List(history.Message) {
  let assert #(200, body) =
    support.call(context, turn, turn.token, "context", "context", [
      #("tools_bytes", json.int(100)),
    ])
  let assert Ok(events) =
    json.parse(
      body,
      decode.at(["messages"], decode.list(history_wire.event_decoder())),
    )
  use event <- list.map(events)
  let assert history.Said(row) = event
  row
}

fn message(row: history.Message) -> agent_loop.Message {
  case row {
    history.System(text) -> agent_loop.system_message(text)
    history.User(text) -> agent_loop.user_message(text)
    history.ModelReply(text, reasoning, calls) ->
      agent_loop.assistant_message(
        text,
        reasoning,
        list.map(calls, fn(call) {
          agent_loop.tool_call(call.id, call.name, call.arguments)
        }),
      )
    history.ToolResult(id, content, image) ->
      agent_loop.tool_result_message(id, content, image)
  }
}

/// One step: the request that left the hub, its last message, and the reply,
/// which is journaled with this result.
fn step(
  context: Context,
  turn: Turn,
  sent: Subject(String),
  number: Int,
  result: String,
) -> #(String, String, String) {
  let rows = prepared(context, turn)
  let tools =
    agent_loop.tools_json([
      agent_loop.shared_tool("atlas.read", "Read", json.object([])),
    ])
  let input =
    "{\"messages\":"
    <> agent_loop.messages_json(list.map(rows, message))
    <> ",\"tools\":"
    <> tools
    <> "}"
  let assert #(200, body) =
    support.call(
      context,
      turn,
      turn.token,
      "model-calls",
      "model-" <> int.to_string(number),
      support.model_body_with(support.model, input),
    )
  let assert Ok(reply) =
    json.parse(support.text_of(body, "output"), {
      use text <- decode.field("content", decode.string)
      use reasoning <- decode.field("reasoning", decode.string)
      use calls <- decode.field(
        "tool_calls",
        decode.list({
          use id <- decode.field("id", decode.string)
          use name <- decode.field("name", decode.string)
          use arguments <- decode.field("arguments", decode.string)
          decode.success(history.ToolCall(id:, name:, arguments:))
        }),
      )
      decode.success(history.ModelReply(text, reasoning, calls))
    })
  let assert history.ModelReply(reasoning:, tool_calls: [call], ..) = reply
  record(context, turn, [
    reply,
    history.ToolResult(call.id, result, option.None),
  ])
  let assert Ok(body) = process.receive(sent, within: 1000)
  let last = case list.last(rows) {
    Ok(history.User(text)) -> text
    Ok(history.System(_))
    | Ok(history.ModelReply(..))
    | Ok(history.ToolResult(..))
    | Error(Nil) -> ""
  }
  #(body, last, reasoning)
}

fn charged(database: pog.Connection, turn: Turn) -> List(Int) {
  let assert Ok(found) =
    pog.query(
      "select c.cost_micro from usage.charge c
       join usage.reservation r on r.request_id = c.request_id
       where r.turn_id = $1",
    )
    |> pog.parameter(pog.text(turn.id))
    |> pog.returning(decode.at([0], decode.int))
    |> pog.execute(database)
  found.rows
}

fn opening(context: Context) -> Turn {
  let turn = support.claimed(context, support.fresh("s"))
  record(context, turn, [history.System("Rules"), history.User("Read")])
  turn
}

fn quoted(text: String) -> String {
  json.to_string(json.string(text))
}

const marked = "\"cache_control\":{\"type\":\"ephemeral\"}"

pub fn a_tool_turn_in_the_format_of_anthropic_test() -> Nil {
  use database <- support.with_database
  let sent = process.new_subject()
  let context = hub(database, "anthropic", serve(sent, messages))
  let turn = opening(context)
  let #(_, _, kept) = step(context, turn, sent, 1, "one")
  let #(second, line, _) = step(context, turn, sent, 2, "two")
  assert string.starts_with(line, "[status line")
  let first_step =
    "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"Read\"}]},"
    <> "{\"role\":\"assistant\",\"content\":["
    <> "{\"signature\":\"EqQBCg==\",\"thinking\":\"\",\"type\":\"thinking\"},"
    <> "{\"type\":\"tool_use\",\"id\":\"call_1\",\"name\":\"atlas_read\",\"input\":{\"report\":\"a\"}}]},"
    <> "{\"role\":\"user\",\"content\":[{\"type\":\"tool_result\",\"tool_use_id\":\"call_1\",\"content\":\"one\""
  assert second
    == "{\"model\":\"synthetic-model\",\"max_tokens\":"
    <> int.to_string(models.max_output_tokens(context.route))
    <> ",\"stream\":true,\"tools\":[{\"name\":\"atlas_read\",\"input_schema\":{\"type\":\"object\"},\"description\":\"Read\"}],"
    <> "\"system\":[{\"type\":\"text\",\"text\":\"Rules\","
    <> marked
    <> "}],\"messages\":["
    <> first_step
    <> ","
    <> marked
    <> "},{\"type\":\"text\",\"text\":"
    <> quoted(line)
    <> "}]}]}"

  // The third request goes on behind the second one, its status line included.
  let #(third, _, _) = step(context, turn, sent, 3, "three")
  assert string.contains(
    third,
    first_step
      <> "},{\"type\":\"text\",\"text\":"
      <> quoted(line)
      <> "}]},{\"role\":\"assistant\",\"content\":[{\"signature\"",
  )
  // 100 x 1 + 700 x 0.1 + 200 x 1.25 + 10 x 2 microdollars each.
  assert charged(database, turn) == [440, 440, 440]

  // Another engine finds the same text in the journal.
  let assert #(200, journal) =
    support.call(context, turn, turn.token, "history", "history", [])
  assert string.contains(journal, quoted(kept))
}

pub fn a_tool_turn_in_the_format_of_responses_test() -> Nil {
  use database <- support.with_database
  let sent = process.new_subject()
  let context = hub(database, "responses", serve(sent, responses))
  let turn = opening(context)
  let _ = step(context, turn, sent, 1, "one")
  let #(second, line, _) = step(context, turn, sent, 2, "two")
  let assert Ok(#(before, after)) =
    string.split_once(second, "\"prompt_cache_key\":\"")
  assert before
    == "{\"model\":\"synthetic-model\",\"max_output_tokens\":"
    <> int.to_string(models.max_output_tokens(context.route))
    <> ",\"stream\":true,\"store\":false,"
  let first_step =
    "{\"role\":\"user\",\"content\":\"Read\"},"
    <> "{\"encrypted_content\":\"EqQBCg==\",\"id\":\"rs_1\",\"summary\":[],\"type\":\"reasoning\"},"
    <> "{\"type\":\"function_call\",\"call_id\":\"call_1\",\"name\":\"atlas_read\",\"arguments\":\"{\\\"report\\\":\\\"a\\\"}\"},"
    <> "{\"type\":\"function_call_output\",\"call_id\":\"call_1\",\"output\":\"one\"},"
    <> "{\"role\":\"user\",\"content\":"
    <> quoted(line)
    <> "}"
  assert string.drop_start(after, 32)
    == "\",\"tools\":[{\"type\":\"function\",\"name\":\"atlas_read\",\"description\":\"Read\",\"parameters\":{},\"strict\":false}],"
    <> "\"instructions\":\"Rules\",\"input\":["
    <> first_step
    <> "]}"
  let #(third, _, _) = step(context, turn, sent, 3, "three")
  assert string.contains(third, first_step <> ",{\"encrypted_content\"")
  assert charged(database, turn) == [440, 440, 440]
}
