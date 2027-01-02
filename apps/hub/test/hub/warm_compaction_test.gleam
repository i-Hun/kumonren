//// Real hub, PostgreSQL and OpenAI wire encoder; loopback provider only.

import agent_loop
import gleam/bit_array
import gleam/bytes_tree
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http/request.{type Request}
import gleam/http/response
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import history
import hub/context.{type Context, Context}
import hub/context_plan
import hub/delegation_support as split
import hub/handoff
import hub/history_wire
import hub/model_profile
import hub/split_guard
import hub/status_line
import hub/support.{type Turn}
import hub/team_board_support as board
import identity
import mist
import models
import sessions
import usage

const quotes = "{\"facts\":[\"42\"],\"instructions\":[\"Keep blue\"]}"

const expected = "Facts: 42\nInstructions: Keep blue"

fn opening() -> List(history.Message) {
  [
    history.System("Rules"),
    history.User("Find the number"),
    history.ModelReply("42" <> string.repeat("a", 1650), "", []),
    history.User("Keep blue"),
    history.ModelReply(string.repeat("b", 1650), "", []),
  ]
}

fn recent() -> String {
  string.repeat("recent", 100)
}

fn provider(sent: process.Subject(String)) -> models.Provider {
  let port = process.new_subject()
  let assert Ok(_) =
    mist.new(fn(received: Request(mist.Connection)) {
      let assert Ok(request) = mist.read_body(received, 1_000_000)
      let assert Ok(text) = bit_array.to_string(request.body)
      process.send(sent, text)
      let content = case string.contains(text, "Handoff.") {
        True -> quotes
        False -> recent()
      }
      let body =
        "{\"model\":\"synthetic-model\",\"choices\":[{\"message\":{\"content\":"
        <> json.to_string(json.string(content))
        <> "}}],\"usage\":{\"prompt_tokens\":"
        <> int.to_string(bit_array.byte_size(request.body))
        <> ",\"completion_tokens\":10}}"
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
      key: "synthetic",
      timeout_ms: 5000,
      effort: "",
      plan: [],
    )
  provider
}

fn record(
  context: Context,
  turn: Turn,
  messages: List(history.Message),
) -> Nil {
  let assert #(200, _) =
    support.call(context, turn, turn.token, "events", support.fresh("row"), [
      #("events", history_wire.messages(messages)),
    ])
  Nil
}

/// The turn counts against its own limits.
fn own(context: Context, turn: Turn) -> split_guard.Allowance {
  split_guard.Allowance(
    turn_id: turn.id,
    limit_micro: Some(context.turn_limit_micro),
    request_limit: context.turn_request_limit,
  )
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

fn tools() -> String {
  agent_loop.tools_json([
    agent_loop.shared_tool("atlas.read", "Read a report", json.object([])),
  ])
}

fn pay(
  context: Context,
  turn: Turn,
  key: String,
  rows: List(agent_loop.Message),
) -> #(String, Int) {
  let input =
    "{\"messages\":"
    <> agent_loop.messages_json(rows)
    <> ",\"tools\":"
    <> tools()
    <> "}"
  let assert #(200, body) =
    support.call(
      context,
      turn,
      turn.token,
      "model-calls",
      key,
      support.model_body_with(support.model, input),
    )
  #(support.text_of(body, "output"), string.code_unit_size(input))
}

pub fn a_refused_small_copy_buys_one_summary_and_one_smaller_reply_test() -> Nil {
  use database <- support.with_database
  let sent = process.new_subject()
  let provider =
    models.provider(fn(request) {
      process.send(sent, request)
      case string.ends_with(request.request_id, "/model-3") {
        True -> Error(models.Interrupted(models.ContextOverflow))
        False ->
          Ok(models.Answer(support.model, output("short"), 100, 10, 0, 0))
      }
    })
  let base = support.hub(database, Some(provider))
  let context = Context(..base, input_tokens: 100_000)
  let turn = support.claimed(context, support.fresh("overflow"))
  record(context, turn, opening())
  let bytes = string.code_unit_size(tools())
  let prepare = fn() {
    let assert #(200, body) =
      support.call(context, turn, turn.token, "context", "context", [
        #("tools_bytes", json.int(bytes)),
      ])
    body
  }
  let input = fn(body) {
    let assert Ok(events) =
      json.parse(
        body,
        decode.at(["messages"], decode.list(history_wire.event_decoder())),
      )
    let rows =
      list.map(events, fn(event) {
        let assert history.Said(row) = event
        message(row)
      })
    "{\"messages\":"
    <> agent_loop.messages_json(rows)
    <> ",\"tools\":"
    <> tools()
    <> "}"
  }
  let original = input(prepare())
  let retry = "model-3-compact-1"
  let refused = #(409, "{\"error\":\"context_overflow\"}")
  assert submit(context, turn, #("model-3", original)) == refused
  assert submit(context, turn, #("model-3", original)) == refused
  assert submit(context, turn, #(retry, original)).0 == 409
  let plan = prepare()
  assert support.text_of(plan, "state") == "summarize"
  let summary = order(context, turn, tools())
  let assert #(200, receipt) = submit(context, turn, summary)
  assert submit(context, turn, summary) == #(200, receipt)
  let ready = prepare()
  assert support.text_of(ready, "state") == "ready"
  assert json.parse(ready, decode.at(["retry"], decode.int)) == Ok(1)
  let smaller = input(ready)
  assert string.code_unit_size(smaller) < string.code_unit_size(original)
  assert string.contains(smaller, "Keep blue")
  assert submit(context, turn, #(retry, original)).0 == 409
  let assert #(200, answer) = submit(context, turn, #(retry, smaller))
  assert input(prepare()) == smaller
  assert submit(context, turn, #(retry, smaller)) == #(200, answer)
  let assert Ok(first) = process.receive(sent, 0)
  let assert Ok(paid) = process.receive(sent, 0)
  let assert Ok(last) = process.receive(sent, 0)
  assert first.request_id == turn.id <> "/model-3"
  assert paid.request_id == turn.id <> "/" <> summary.0
  assert last.request_id == first.request_id <> "/compact-1"
  assert process.receive(sent, 0) == Error(Nil)
  let assert Ok([held, charged]) =
    usage.attempts(database, turn.id, first.request_id)
  assert held.cost_micro == None
  assert charged.cost_micro == Some(120)
  assert models.last_input(database, first.request_id, support.model)
    == Ok(Some(#(100, string.code_unit_size(smaller))))
}

pub fn the_paid_handoff_extends_the_last_serialized_request_test() -> Nil {
  use database <- support.with_database
  let sent = process.new_subject()
  let base = support.hub(database, Some(provider(sent)))
  let assert Ok(route) = models.caching(base.route, 100_000, 1_250_000, True)
  let context =
    Context(
      ..base,
      route:,
      input_tokens: 8192,
      model_profile: model_profile.Guided,
    )
  let turn = support.claimed(context, support.fresh("s"))
  extends_the_last_request(context, sent, turn, own(context, turn))
}

/// A worker reserves under the turn of its lead: the line and the attempts of
/// its requests are read there, with the limits that the split leaves.
pub fn a_worker_handoff_extends_its_last_serialized_request_test() -> Nil {
  use world <- board.with_world
  let lead = split.lead(world)
  split.splits(world.context, lead.turn, split.two())
  let sent = process.new_subject()
  let context =
    caching(Context(..world.context, provider: Some(provider(sent))))
  let #(worker, _) = split.take(context, "Do First")
  let assert Ok(grant) =
    identity.verify_turn_token(
      context.turn_key,
      context.clock,
      worker.token,
      worker.id,
    )
  let assert Ok(allowance) =
    split_guard.allowance(context, grant.session_id, worker.id)
  assert allowance.turn_id == lead.turn.id
  assert allowance.request_limit == context.turn_request_limit - 1
  extends_the_last_request(context, sent, worker, allowance)
}

fn extends_the_last_request(
  context: Context,
  sent: process.Subject(String),
  turn: Turn,
  allowance: split_guard.Allowance,
) -> Nil {
  let bytes = string.code_unit_size(tools())
  record(context, turn, opening())
  let assert Ok(plan) = context_plan.plan(context, turn.id, bytes)
  let assert Ok(history.Ready(rows, _)) =
    status_line.add(
      context,
      turn.id,
      allowance,
      plan,
      context.input_tokens - bytes,
      0,
    )
  let _ = pay(context, turn, "model-3", list.map(rows, message))
  let assert Ok(previous) = process.receive(sent, 1000)
  record(context, turn, [history.ModelReply(recent(), "", [])])
  let assert Ok(history.Summarize(cut, source, tokens, size)) =
    context_plan.plan(context, turn.id, bytes)
  let assert Ok(ready) =
    agent_loop.prepare_request(
      prepare: fn() {
        let assert Ok(current) = context_plan.plan(context, turn.id, bytes)
        case current {
          history.Ready(lines, _) ->
            Ok(agent_loop.ready(list.map(lines, message)))
          history.Summarize(..) ->
            Ok(agent_loop.summarize(
              cut,
              list.map(source, message),
              tokens,
              size,
            ))
          history.TooLarge(..) -> Error(agent_loop.unavailable())
        }
      },
      summarize: fn(through, rows) {
        let #(output, _) =
          pay(context, turn, "summary-" <> int.to_string(through), rows)
        Ok(support.text_of(output, "content"))
      },
      record: fn(through, text) {
        let event =
          json.object([
            #("kind", json.string("summary")),
            #("through", json.int(through)),
            #("text", json.string(text)),
          ])
        let assert #(200, _) =
          support.call(
            context,
            turn,
            turn.token,
            "events",
            "summary-" <> int.to_string(through),
            [#("events", json.preprocessed_array([event]))],
          )
        Ok(Nil)
      },
    )
  let assert Ok(handoff) = process.receive(sent, 1000)
  assert string.starts_with(handoff, string.drop_end(previous, 2) <> ",")
  assert string.contains(previous, "\"tools\":[{\"type\":\"function\"")
  assert string.contains(
    previous,
    " of " <> int.to_string(allowance.request_limit) <> " used.",
  )
  assert string.contains(handoff, recent())
  assert string.contains(handoff, "Call no tool.")
  assert ready
    == [
      agent_loop.system_message("Rules"),
      agent_loop.user_message("Find the number"),
      agent_loop.user_message("Keep blue"),
      agent_loop.user_message("Summary of the earlier work:\n" <> expected),
      agent_loop.assistant_message(recent(), "", []),
    ]
  assert process.receive(sent, 0) == Error(Nil)
}

fn output(text: String) -> String {
  json.object([
    #("content", json.string(text)),
    #("tool_calls", json.preprocessed_array([])),
    #("cut", json.bool(False)),
  ])
  |> json.to_string
}

/// Model requests must still fill the window after measurement. Summary
/// requests do not measure the journal and keep their fixed price.
fn input_tokens(request: models.Request) -> Int {
  case string.contains(request.request_id, "/model-") {
    True -> string.code_unit_size(request.input)
    False -> 100
  }
}

fn synthetic(
  warm: String,
  cold: String,
  sent: process.Subject(String),
  during: fn() -> Nil,
) -> models.Provider {
  models.provider(fn(request) {
    let body = case
      string.contains(request.input, "Handoff."),
      string.contains(request.input, "Retell the work")
    {
      True, _ -> {
        process.send(sent, "warm")
        assert request.show == None
        during()
        warm
      }
      False, True -> {
        process.send(sent, "selected")
        assert !string.contains(request.input, recent())
        assert string.contains(request.input, "42")
        assert string.contains(request.input, "Keep blue")
        assert string.contains(request.input, "instructions")
        cold
      }
      False, False -> output(recent())
    }
    Ok(models.Answer(support.model, body, input_tokens(request), 10, 0, 0))
  })
}

fn fixture(context: Context, session: String) -> #(Turn, Int) {
  let turn = support.claimed(context, session)
  record(context, turn, opening())
  #(turn, previous(context, turn, "model-3"))
}

/// The expected charge is one microdollar per input byte and two per output token.
fn previous(context: Context, turn: Turn, key: String) -> Int {
  let bytes = string.code_unit_size(tools())
  let assert Ok(plan) = context_plan.plan(context, turn.id, bytes)
  let assert Ok(history.Ready(rows, _)) =
    status_line.add(
      context,
      turn.id,
      own(context, turn),
      plan,
      context.input_tokens - bytes,
      0,
    )
  let #(_, input_bytes) = pay(context, turn, key, list.map(rows, message))
  record(context, turn, [history.ModelReply(recent(), "", [])])
  input_bytes + 2 * 10
}

fn order(context: Context, turn: Turn, tools: String) -> #(String, String) {
  let assert Ok(history.Summarize(cut, source, tokens, _)) =
    context_plan.plan(context, turn.id, string.code_unit_size(tools))
  #("summary-" <> int.to_string(cut), handoff.cold(source, tokens, tools))
}

fn submit(
  context: Context,
  turn: Turn,
  order: #(String, String),
) -> #(Int, String) {
  support.call(
    context,
    turn,
    turn.token,
    "model-calls",
    order.0,
    support.model_body_with(support.model, order.1),
  )
}

fn caching(context: Context) -> Context {
  let assert Ok(route) = models.caching(context.route, 100_000, 1_250_000, True)
  Context(
    ..context,
    route:,
    input_tokens: 8192,
    model_profile: model_profile.Guided,
  )
}

fn result_of(body: String) -> String {
  support.text_of(support.text_of(body, "output"), "content")
}

pub fn synthetic_identical_histories_and_invalid_warm_fallback_test() -> Nil {
  use database <- support.with_database
  use #(cache, warm, paths) <- list.each([
    #(False, quotes, ["selected"]),
    #(True, quotes, ["warm"]),
    #(True, "{\"facts\":[\"recent\"],\"instructions\":[]}", ["warm", "selected"]),
  ])
  let sent = process.new_subject()
  let provider = synthetic(output(warm), output(expected), sent, fn() { Nil })
  let base = support.hub(database, Some(provider))
  let context = case cache {
    True -> caching(base)
    False ->
      Context(..base, input_tokens: 8192, model_profile: model_profile.Guided)
  }
  let #(turn, cost) = fixture(context, support.fresh("s"))
  let request = order(context, turn, tools())
  let injected = string.drop_end(request.1, 1) <> ",\"messages\":[]}"
  assert submit(context, turn, #(request.0, injected)).0 == 422
  let assert #(200, body) = submit(context, turn, request)
  assert result_of(body) == expected
  let restart =
    Context(
      ..context,
      answers: models.postgres(database),
      history: history.postgres(database),
    )
  assert submit(restart, turn, request) == #(200, body)
  assert submit(restart, turn, #(request.0, request.1 <> " ")).0 != 200
  let assert Ok(events) = history.read_history(restart.history, turn.id)
  assert list.length(events) == 7
  assert context.turn_costs([turn.id])
    == Ok([
      #(turn.id, usage.TurnCost(cost + 120 * list.length(paths), 0)),
    ])
  list.each(paths, fn(path) {
    assert process.receive(sent, 0) == Ok(path)
    let key = case path {
      "warm" -> string.replace(request.0, "summary-", "handoff-")
      _ -> request.0
    }
    let assert Ok([attempt]) =
      usage.attempts(database, turn.id, turn.id <> "/" <> key)
    assert attempt.cached_input_tokens == Some(0)
    assert attempt.cost_micro == Some(120)
    let assert Some(ms) = attempt.latency_ms
    assert ms >= 0
  })
  assert process.receive(sent, 0) == Error(Nil)
}

pub fn no_room_or_different_tools_uses_only_the_selected_slice_test() -> Nil {
  use database <- support.with_database
  use large <- list.each([True, False])
  let sent = process.new_subject()
  let context =
    caching(support.hub(
      database,
      Some(synthetic(output(quotes), output(expected), sent, fn() { Nil })),
    ))
  let #(turn, _) = fixture(context, support.fresh("s"))
  let schema = case large {
    True -> {
      record(context, turn, [history.User(string.repeat("tail", 1000))])
      tools()
    }
    False -> string.replace(tools(), "Read a report", "Read b report")
  }
  let assert #(200, body) = submit(context, turn, order(context, turn, schema))
  assert result_of(body) == expected
  assert process.receive(sent, 0) == Ok("selected")
  assert process.receive(sent, 0) == Error(Nil)
}

pub fn stop_concurrent_append_or_invalid_fallback_never_publishes_test() -> Nil {
  use database <- support.with_database
  use mode <- list.each(["stop", "append", "invalid"])
  let sent = process.new_subject()
  let bad = "{\"content\":\"malicious\",\"tool_calls\":[{\"name\":\"write\"}]}"
  let provider = synthetic(bad, bad, sent, fn() { Nil })
  let context = caching(support.hub(database, Some(provider)))
  let session = support.fresh("s")
  let #(turn, _) = fixture(context, session)
  let request = order(context, turn, tools())
  let assert Ok(before) = history.read_history(context.history, turn.id)
  let during = fn() {
    case mode {
      "stop" -> {
        let assert Ok(_) = sessions.stop_turn(context.turns, session, turn.id)
        Nil
      }
      "append" -> record(context, turn, [history.User("late correction")])
      _ -> Nil
    }
  }
  let live =
    Context(..context, provider: Some(synthetic(bad, bad, sent, during)))
  assert submit(live, turn, request).0 != 200
  assert process.receive(sent, 0) == Ok("warm")
  let assert Ok(after) = history.read_history(context.history, turn.id)
  case mode {
    "append" -> {
      assert list.take(after, 6) == before
      assert list.last(after)
        == Ok(history.Recorded(7, history.Said(history.User("late correction"))))
    }
    "invalid" -> {
      assert process.receive(sent, 0) == Ok("selected")
      assert submit(live, turn, request).0 == 422
      assert after == before
    }
    _ -> {
      assert after == before
    }
  }
  assert process.receive(sent, 0) == Error(Nil)
}

pub fn a_new_claim_recovers_a_paid_handoff_before_the_checkpoint_test() -> Nil {
  use database <- support.with_database
  let sent = process.new_subject()
  let replacement = process.new_subject()
  let session = support.fresh("s")
  let restarted = caching(support.hub(database, None))
  support.drain(restarted)
  let during = fn() {
    // The first worker loses its lease while the answer is in flight.
    process.sleep(1100)
    let #(key, body) =
      support.claim_until(restarted, "Compare " <> session, 1000)
    process.send(
      replacement,
      support.Turn(
        support.text_of(body, "turn_id"),
        support.text_of(body, "token"),
        key,
      ),
    )
  }
  let provider = synthetic(output(quotes), output(expected), sent, during)
  let short = Context(..restarted, provider: Some(provider), claim_seconds: 1)
  let #(first, cost) = fixture(short, session)
  let request = order(short, first, tools())
  let assert Ok(before) = history.read_history(short.history, first.id)
  assert submit(short, first, request) == #(409, "{\"error\":\"claim_lost\"}")
  assert history.read_history(short.history, first.id) == Ok(before)
  let assert Ok(second) = process.receive(replacement, 0)
  assert first.id == second.id
  let next = caching(support.hub(database, Some(provider)))
  let assert #(200, body) = submit(next, second, request)
  assert result_of(body) == expected
  assert submit(next, second, request) == #(200, body)
  let assert Ok(after) = history.read_history(next.history, first.id)
  assert list.length(after) == 7
  assert process.receive(sent, 0) == Ok("warm")
  assert process.receive(sent, 0) == Error(Nil)
  assert next.turn_costs([first.id])
    == Ok([#(first.id, usage.TurnCost(cost + 120, 0))])
}

/// A claim taken over by an engine whose texts a release has changed.
fn replaced(context: Context, turn: Turn) -> Turn {
  let assert Ok(Nil) = sessions.release_claim(context.database, turn.id, 1)
  let key = support.fresh("claim")
  let assert #(200, body) = support.claim(context, key)
  assert support.text_of(body, "turn_id") == turn.id
  support.Turn(turn.id, support.text_of(body, "token"), key)
}

pub fn a_changed_engine_buys_its_own_summary_after_a_lost_handoff_test() -> Nil {
  use database <- support.with_database
  let sent = process.new_subject()
  let answering =
    synthetic(output(quotes), output(expected), sent, fn() { Nil })
  let context = caching(support.hub(database, Some(answering)))
  support.drain(context)
  let #(first, _) = fixture(context, support.fresh("s"))
  let lost =
    models.provider(fn(_) { Error(models.Interrupted(models.Lost("closed"))) })
  let request = order(context, first, tools())
  assert submit(Context(..context, provider: Some(lost)), first, request).0
    == 502
  let changed = string.replace(tools(), "Read a report", "Read b report")
  // Only for another engine: this one may still get the answer it paid for.
  assert submit(context, first, order(context, first, changed)).0 == 409
  let next = replaced(context, first)
  let request = order(context, next, changed)
  let assert #(200, body) = submit(context, next, request)
  assert result_of(body) == expected
  assert submit(context, next, request) == #(200, body)
  assert process.receive(sent, 0) == Ok("selected")
  assert process.receive(sent, 0) == Error(Nil)
}

/// Longer texts of the tools can leave too little room for the request that the
/// earlier engine has reserved, so a summary has to change it.
pub fn a_changed_engine_may_summarize_before_a_lost_request_test() -> Nil {
  use database <- support.with_database
  let lost =
    models.provider(fn(_) { Error(models.Interrupted(models.Lost("closed"))) })
  let context = caching(support.hub(database, Some(lost)))
  support.drain(context)
  let first = support.claimed(context, support.fresh("s"))
  record(context, first, opening())
  let bytes = string.code_unit_size(tools())
  let assert Ok(history.Ready(..)) = context_plan.plan(context, first.id, bytes)
  let input = "{\"messages\":[],\"tools\":" <> tools() <> "}"
  assert submit(context, first, #("model-3", input)).0 == 502
  let longer =
    string.replace(tools(), "Read a report", string.repeat("Read ", 2000))
  let answering =
    models.provider(fn(_) {
      Ok(models.Answer(support.model, output(expected), 100, 10, 0, 0))
    })
  let context = Context(..context, provider: Some(answering))
  // The request that this engine has reserved stays as it is.
  assert submit(context, first, order(context, first, longer))
    == #(409, "{\"error\":\"unsafe_cut\"}")
  let next = replaced(context, first)
  let assert #(200, body) = submit(context, next, order(context, next, longer))
  assert result_of(body) == expected
  let assert Ok(history.Ready(..)) =
    context_plan.plan(context, next.id, string.code_unit_size(longer))
  Nil
}

fn steering(context: Context, turn: Turn) -> List(#(Int, String)) {
  let assert #(200, body) =
    support.call(context, turn, turn.token, "steering", "poll", [])
  let item = {
    use sequence <- decode.field("sequence", decode.int)
    use text <- decode.field("text", decode.string)
    decode.success(#(sequence, text))
  }
  let assert Ok(messages) =
    json.parse(body, decode.at(["messages"], decode.list(item)))
  messages
}

pub fn reclaim_recovers_the_paid_handoff_before_admitting_steering_test() -> Nil {
  use database <- support.with_database
  let sent = process.new_subject()
  let answered = process.new_subject()
  let provider =
    synthetic(output(quotes), output(expected), sent, fn() {
      process.send(answered, Nil)
    })
  let context = caching(support.hub(database, Some(provider)))
  support.drain(context)
  let session = support.fresh("s")
  let #(first, cost) = fixture(context, session)
  let request = order(context, first, tools())
  let assert Ok(before) = history.read_history(context.history, first.id)
  // The rights check after settlement runs before the publication lock.
  let conversations =
    context.Conversations(..context.conversations, right: fn(id) {
      case process.receive(answered, 0) {
        Error(Nil) -> Nil
        Ok(Nil) -> {
          let assert Ok([paid]) =
            usage.attempts(database, first.id, first.id <> "/handoff-5")
          assert paid.cost_micro == Some(120)
          assert context.accept_message(session, "edit", "use B", "local")
            == Ok(sessions.Accepted(2))
          let assert Ok(Nil) = sessions.release_claim(database, first.id, 1)
          Nil
        }
      }
      context.conversations.right(id)
    })
  assert submit(Context(..context, conversations:), first, request)
    == #(409, "{\"error\":\"claim_lost\"}")
  let #(key, claim) = support.claim_until(context, "Compare " <> session, 1000)
  assert support.text_of(claim, "turn_id") == first.id
  let next = support.Turn(first.id, support.text_of(claim, "token"), key)
  assert history.read_history(context.history, next.id) == Ok(before)
  let assert Ok([_, unread]) = sessions.read_session(context.turns, session)
  assert unread.correction == Some(sessions.Unread)

  // A restarted worker polls before it replans. Delivering even this short
  // correction now changes the journal boundary of the paid request.
  assert steering(context, next) == []
  let assert #(200, body) = submit(context, next, order(context, next, tools()))
  assert result_of(body) == expected
  let assert [#(sequence, text)] = steering(context, next)
  assert #(sequence, text) == #(2, "use B")
  let correction =
    json.object([
      #("kind", json.string("user")),
      #("sequence", json.int(sequence)),
      #("text", json.string(text)),
    ])
  let assert #(200, _) =
    support.call(context, next, next.token, "events", "edit", [
      #("events", json.preprocessed_array([correction])),
    ])
  assert steering(context, next) == []
  assert history.read_history(context.history, next.id)
    == Ok(
      list.append(before, [
        history.Recorded(7, history.Compacted(history.Summarized(5, expected))),
        history.Recorded(8, history.Said(history.User("use B"))),
      ]),
    )
  assert process.receive(sent, 0) == Ok("warm")
  assert process.receive(sent, 0) == Error(Nil)
  assert context.turn_costs([next.id])
    == Ok([#(next.id, usage.TurnCost(cost + 120, 0))])
}

fn second_reply(context: Context, turn: Turn) -> Int {
  record(context, turn, [
    history.ModelReply(string.repeat("x", 1300), "", []),
    history.ModelReply(string.repeat("y", 1400), "", []),
  ])
  previous(context, turn, "model-6")
}

pub fn a_previous_assistant_fact_cannot_become_a_user_instruction_test() -> Nil {
  use database <- support.with_database
  let sent = process.new_subject()
  let provider = synthetic(output(quotes), output(expected), sent, fn() { Nil })
  let context = caching(support.hub(database, Some(provider)))
  let #(turn, _) = fixture(context, support.fresh("s"))
  let assert #(200, first) =
    submit(context, turn, order(context, turn, tools()))
  assert result_of(first) == expected
  assert process.receive(sent, 0) == Ok("warm")

  let _ = second_reply(context, turn)
  let second = order(context, turn, tools())
  let promote =
    models.provider(fn(request) {
      let text = case string.contains(request.input, "Handoff.") {
        True -> {
          process.send(sent, "warm")
          "{\"facts\":[\"42\"],\"instructions\":[\"42\"]}"
        }
        False -> {
          process.send(sent, "selected")
          assert string.contains(request.input, "Keep blue")
          expected
        }
      }
      Ok(models.Answer(support.model, output(text), 100, 10, 0, 0))
    })
  let assert #(200, body) =
    submit(Context(..context, provider: Some(promote)), turn, second)
  assert result_of(body) == expected
  assert process.receive(sent, 0) == Ok("warm")
  assert process.receive(sent, 0) == Ok("selected")
  assert process.receive(sent, 0) == Error(Nil)
  let assert Ok(rows) = history.read_history(context.history, turn.id)
  assert list.last(rows)
    == Ok(history.Recorded(
      11,
      history.Compacted(history.Summarized(9, expected)),
    ))
}

pub fn a_later_retelling_cannot_enter_an_earlier_selected_checkpoint_test() -> Nil {
  use database <- support.with_database
  let sent = process.new_subject()
  // Reflect the leak so the test can observe both the paid input and the
  // persisted checkpoint, rather than trusting a canned summary.
  let provider =
    models.provider(fn(request) {
      process.send(sent, request.input)
      let summary = case string.contains(request.input, "LATER_ONLY") {
        True -> "42 LATER_ONLY"
        False -> "42"
      }
      Ok(models.Answer(support.model, output(summary), 100, 10, 0, 0))
    })
  let context =
    Context(
      ..support.hub(database, Some(provider)),
      input_tokens: 4096,
      model_profile: model_profile.Free,
    )
  let turn = support.claimed(context, support.fresh("s"))
  record(context, turn, [
    history.System("Rules"),
    history.User("Task"),
    history.ModelReply("42" <> string.repeat("a", 2900), "", [
      history.ToolCall("read", "atlas.read", "{}"),
    ]),
  ])
  let start =
    json.object([
      #("kind", json.string("started")),
      #("call_id", json.string("read")),
    ])
  let assert #(200, _) =
    support.call(context, turn, turn.token, "events", "start", [
      #("events", json.preprocessed_array([start])),
    ])
  record(context, turn, [
    history.ToolResult("read", string.repeat("original", 24), None),
    history.ModelReply(string.repeat("recent", 180), "", []),
  ])
  let assert #(200, _) =
    support.call(context, turn, turn.token, "edit-result", "edit", [
      #("result", json.int(5)),
      #("action", json.string("retell")),
      #("text", json.string("LATER_ONLY")),
    ])
  let assert Ok(before) = history.read_history(context.history, turn.id)
  assert list.last(before)
    == Ok(history.Recorded(
      7,
      history.Compacted(history.ResultRetold(5, "LATER_ONLY")),
    ))
  let request = order(context, turn, tools())
  assert request.0 == "summary-5"
  let assert #(200, _) = submit(context, turn, request)
  let assert Ok(input) = process.receive(sent, 0)
  assert string.contains(input, "Retell the work")
  let assert Ok(after) = history.read_history(context.history, turn.id)
  let assert Ok(history.Recorded(
    8,
    history.Compacted(history.Summarized(5, text)),
  )) = list.last(after)
  assert list.take(after, 7) == before
  assert string.contains(text, "42")
  assert #(
      string.contains(input, "LATER_ONLY"),
      string.contains(text, "LATER_ONLY"),
    )
    == #(False, False)
}

pub fn repeated_compactions_across_restart_keep_one_receipt_per_cut_test() -> Nil {
  use database <- support.with_database
  let sent = process.new_subject()
  let provider = synthetic(output(quotes), output(expected), sent, fn() { Nil })
  let context = caching(support.hub(database, Some(provider)))
  let #(turn, first_cost) = fixture(context, support.fresh("s"))
  let first = order(context, turn, tools())
  let assert #(200, original) = submit(context, turn, first)
  let next =
    Context(
      ..context,
      answers: models.postgres(database),
      history: history.postgres(database),
    )
  let second_cost = second_reply(next, turn)
  let second = order(next, turn, tools())
  assert first.0 != second.0
  let assert #(200, body) = submit(next, turn, second)
  assert result_of(body) == expected
  assert submit(next, turn, first) == #(200, original)
  assert submit(next, turn, second) == #(200, body)
  assert process.receive(sent, 0) == Ok("warm")
  assert process.receive(sent, 0) == Ok("warm")
  assert process.receive(sent, 0) == Error(Nil)
  assert context.turn_costs([turn.id])
    == Ok([#(turn.id, usage.TurnCost(first_cost + second_cost + 2 * 120, 0))])
  let assert Ok(rows) = history.read_history(next.history, turn.id)
  assert list.length(rows) == 11
}

pub fn free_routes_start_while_the_previous_copy_and_output_still_fit_test() -> Nil {
  use database <- support.with_database
  let sent = process.new_subject()
  let base =
    support.hub(
      database,
      Some(synthetic(output(quotes), output(expected), sent, fn() { Nil })),
    )
  let context = Context(..caching(base), model_profile: model_profile.Free)
  let turn = support.claimed(context, support.fresh("s"))
  record(
    context,
    turn,
    list.append(opening(), [history.User(string.repeat("x", 1500))]),
  )
  let _ = previous(context, turn, "model-3")
  let bytes = string.code_unit_size(tools())
  let assert Ok(history.Ready(..)) =
    context_plan.plan(Context(..context, route: base.route), turn.id, bytes)
  let assert #(200, _) = submit(context, turn, order(context, turn, tools()))
  assert process.receive(sent, 0) == Ok("warm")
  assert process.receive(sent, 0) == Error(Nil)
}

pub fn scope_changes_cannot_reuse_an_answer_or_a_prefix_test() -> Nil {
  use database <- support.with_database
  let sent = process.new_subject()
  let context =
    caching(support.hub(
      database,
      Some(synthetic(output(quotes), output(expected), sent, fn() { Nil })),
    ))
  let #(turn, _) = fixture(context, support.fresh("s"))
  let assert Ok(grant) =
    identity.verify_turn_token(
      context.turn_key,
      context.clock,
      turn.token,
      turn.id,
    )
  let request = order(context, turn, tools())
  let digest = fn(grant) {
    models.request_digest(handoff.route(context, grant), request.1)
  }
  list.each(
    [
      identity.Grant(..grant, model: "other"),
      identity.Grant(..grant, session_id: "other"),
      identity.Grant(..grant, tools: ["different"]),
      identity.Grant(..grant, written_agent: Some("other:1")),
    ],
    fn(other) {
      assert digest(other) != digest(grant)
    },
  )
  let changed =
    Context(
      ..context,
      route: models.scoped(context.route, "different endpoint", 0),
    )
  assert submit(changed, turn, request).0 == 200
  assert process.receive(sent, 0) == Ok("selected")
  assert submit(context, turn, request).0 == 409
  assert submit(context, turn, #("handoff-5", request.1)).0 == 422
  assert process.receive(sent, 0) == Error(Nil)
}

/// The first checkpoint is a `User` row of the second source, yet nobody has
/// said anything since the opening, so there is no instruction to repeat.
pub fn an_unsteered_turn_accepts_a_second_warm_handoff_test() -> Nil {
  use database <- support.with_database
  let sent = process.new_subject()
  let reply = "{\"facts\":[\"42\"],\"instructions\":[]}"
  let provider =
    models.provider(fn(request) {
      let text = case string.contains(request.input, "Handoff.") {
        True -> {
          process.send(sent, "warm")
          output(reply)
        }
        False ->
          case string.contains(request.input, "Retell the work") {
            True -> {
              process.send(sent, "selected")
              output("42")
            }
            False -> output(recent())
          }
      }
      Ok(models.Answer(support.model, text, input_tokens(request), 10, 0, 0))
    })
  let context = caching(support.hub(database, Some(provider)))
  let turn = support.claimed(context, support.fresh("s"))
  record(
    context,
    turn,
    list.filter(opening(), fn(row) { row != history.User("Keep blue") }),
  )
  let _ = previous(context, turn, "model-3")
  let assert #(200, _) = submit(context, turn, order(context, turn, tools()))
  assert process.receive(sent, 0) == Ok("warm")
  assert process.receive(sent, 0) == Error(Nil)

  let _ = second_reply(context, turn)
  let assert #(200, body) = submit(context, turn, order(context, turn, tools()))
  assert result_of(body) == "Facts: 42\nInstructions: "
  assert process.receive(sent, 0) == Ok("warm")
  assert process.receive(sent, 0) == Error(Nil)
}

pub fn only_grounded_handoffs_can_replace_the_selected_rows_test() -> Nil {
  let source = list.drop(opening(), 2)
  use bad <- list.each([
    output(" "),
    output("not JSON"),
    output("{\"facts\":[\"42\"],\"instructions\":[]}"),
    output("{\"facts\":[\"42\"],\"instructions\":[\"42\"]}"),
    output("{\"facts\":[\"recent\"],\"instructions\":[\"Keep blue\"]}"),
    output(
      "{\"facts\":[\"42\"],\"instructions\":[\"Keep blue\"],\"files\":[\"guess\"]}",
    ),
    string.replace(output(quotes), "\"cut\":false", "\"cut\":true"),
    string.replace(output(quotes), "\"tool_calls\":[]", "\"tool_calls\":[{}]"),
  ])
  assert handoff.validate(bad, source, ["Keep blue"], 500)
    == Error(handoff.InvalidReply)
  assert handoff.validate(output(quotes), source, ["Keep blue"], 8)
    == Error(handoff.InvalidReply)
  assert handoff.validate(output(quotes), source, ["Keep blue"], 500)
    == Ok(expected)
}

pub fn a_summary_can_repeat_only_instructions_from_the_journal_test() -> Nil {
  let source = [history.User("Summary of the earlier work:\n" <> expected)]
  let promoted = output("{\"facts\":[\"42\"],\"instructions\":[\"42\"]}")
  assert handoff.validate(promoted, source, ["Keep blue"], 500)
    == Error(handoff.InvalidReply)
  assert handoff.validate(output(quotes), source, ["Keep blue"], 500)
    == Ok(expected)

  // The earlier checkpoint quoted only part of the instruction.
  let partial = [history.User("Facts: 42\nInstructions: blue")]
  let dropped = output("{\"facts\":[\"42\"],\"instructions\":[]}")
  assert handoff.validate(dropped, partial, ["Keep blue"], 500)
    == Error(handoff.InvalidReply)
}

pub fn real_batches_supply_only_earlier_evidence_and_the_recent_pair_stays_test() -> Nil {
  use database <- support.with_database
  let seen = process.new_subject()
  let latest = history.ToolCall("new", "atlas.read", "{}")
  let provider =
    models.provider(fn(request) {
      let response = case string.contains(request.input, "Handoff.") {
        True -> {
          process.send(seen, request.input)
          output(quotes)
        }
        False ->
          json.object([
            #("content", json.string(recent())),
            #(
              "tool_calls",
              json.preprocessed_array([
                json.object([
                  #("name", json.string(latest.name)),
                  #("id", json.string(latest.id)),
                  #("arguments", json.string(latest.arguments)),
                ]),
              ]),
            ),
          ])
          |> json.to_string
      }
      Ok(models.Answer(
        support.model,
        response,
        input_tokens(request),
        10,
        50,
        0,
      ))
    })
  let context = caching(support.hub(database, Some(provider)))
  // Unmeasured tools count half their bytes: keep the room for the history
  // at what the cuts below expect.
  let input_tokens = context.input_tokens - string.code_unit_size(tools()) / 2
  let context = Context(..context, input_tokens:)
  let turn = support.claimed(context, support.fresh("s"))
  let write =
    history.ToolCall(
      "old",
      "write",
      "{\"path\":\"secret\",\"content\":\"foo\"}",
    )
  let read = history.ToolCall("read", "atlas.read", "{}")
  record(context, turn, [
    history.System("Rules"),
    history.User("Task"),
    history.ModelReply("42" <> string.repeat("a", 1400), "", [read, write]),
  ])
  let mark = fn(id) {
    json.object([
      #("kind", json.string("started")),
      #("call_id", json.string(id)),
    ])
  }
  let assert #(200, _) =
    support.call(context, turn, turn.token, "events", "start", [
      #("events", json.preprocessed_array([mark("read"), mark("old")])),
    ])
  let report = fn(id) {
    json.object([
      #("call_id", json.string(id)),
      #("outcome", json.string("returned")),
    ])
  }
  let assert #(200, _) =
    support.call(context, turn, turn.token, "events", "results", [
      #(
        "events",
        history_wire.messages([
          history.ToolResult("read", "private", None),
          history.ToolResult("old", "wrote 3 bytes to secret", None),
        ]),
      ),
      #(
        "replay",
        json.object([
          #("kind", json.string("reports")),
          #("reports", json.preprocessed_array([report("read"), report("old")])),
        ]),
      ),
    ])
  record(context, turn, [
    history.User("Keep blue"),
    history.ModelReply(string.repeat("b", 1450), "", []),
  ])
  let bytes = string.code_unit_size(tools())
  let assert Ok(plan) = context_plan.plan(context, turn.id, bytes)
  let assert Ok(history.Ready(lines, _)) =
    status_line.add(
      context,
      turn.id,
      own(context, turn),
      plan,
      context.input_tokens - bytes,
      0,
    )
  let _ = pay(context, turn, "model-3", list.map(lines, message))
  let pair = [
    history.ModelReply(recent(), "", [latest]),
    history.ToolResult("new", "later", None),
  ]
  record(context, turn, pair)
  let request = order(context, turn, tools())
  let assert #(200, body) = submit(context, turn, request)
  let assert Ok(wire) = process.receive(seen, 0)
  assert string.contains(wire, "later")
  let text = result_of(body)
  assert text
    == expected
    <> "\nTool outcomes: 2 returned. Journal confirmed file changes: 1 (latest results: write #7)."
  let assert Ok(history.Ready(kept, _)) =
    context_plan.plan(context, turn.id, bytes)
  assert list.take(list.drop(kept, 2), 1) == [history.User("Keep blue")]
  assert list.drop(kept, 4) == pair
  let assert Ok([attempt]) =
    usage.attempts(database, turn.id, turn.id <> "/handoff-9")
  assert attempt.cached_input_tokens == Some(50)
  assert attempt.cost_micro == Some(75)
  assert process.receive(seen, 0) == Error(Nil)
}
