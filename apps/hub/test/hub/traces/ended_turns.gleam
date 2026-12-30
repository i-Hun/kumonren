//// Turns that ran through the routes of the hub, and receivers of their traces.

import audit
import gleam/bit_array
import gleam/bytes_tree
import gleam/dict
import gleam/erlang/process.{type Subject}
import gleam/http
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/time/timestamp
import hub/collector
import hub/context.{type Context, Context}
import hub/reply_text
import hub/support.{type Turn}
import hub/traces/exporter.{type Exporter, type Pass, Exporter}
import hub/traces/settings.{type Texts, Settings}
import hub/traces/synthetic.{type Span}
import mist
import models
import pog

/// What the turn says, asks and gets.
pub type Said {
  Said(
    system: String,
    question: String,
    reasoning: String,
    arguments: String,
    /// The name of a tool that does not exist.
    invented: String,
    result: String,
    answer: String,
    private_draft: String,
  )
}

pub const plain =
  Said(
    system: "rules",
    question: "task",
    reasoning: "I must read",
    arguments: "{}",
    invented: "none",
    result: "42",
    answer: "It is 42",
    private_draft: "note",
  )

/// How the tests send one request of a turn: the turn, the route, the key and
/// the body.
pub type Call =
  fn(Turn, String, String, List(#(String, Json))) -> #(Int, String)

pub fn direct(context: Context) -> Call {
  fn(turn: Turn, action, key, body) {
    support.call(context, turn, turn.token, action, key, body)
  }
}

pub fn hub(database: pog.Connection) -> Context {
  let provider =
    support.provider(process.new_subject(), support.model, fn() { Nil })
  support.hub(database, Some(provider)) |> support.comparing
}

fn event(kind: String, fields: List(#(String, String))) -> Json {
  json.object([
    #("kind", json.string(kind)),
    ..list.map(fields, fn(field) { #(field.0, json.string(field.1)) })
  ])
}

fn reply(said: Said, text: String, calls: List(#(String, String))) -> Json {
  let calls =
    json.array(calls, fn(call) {
      json.object([
        #("id", json.string(call.0)),
        #("name", json.string(call.1)),
        #("arguments", json.string(said.arguments)),
      ])
    })
  json.object([
    #("kind", json.string("assistant")),
    #("text", json.string(text)),
    #("reasoning", json.string(said.reasoning)),
    #("tool_calls", calls),
  ])
}

/// Two model requests with a tool call and one of no tool between them, then the
/// answer. The person could read only the second reply as it came; the first one
/// holds the private draft, as a reply of the comparison does.
pub fn done(context: Context, call: Call, said: Said) -> Turn {
  let turn = support.claimed(context, support.fresh("traced"))
  let record = fn(key, events) {
    let body = [#("events", json.preprocessed_array(events))]
    let assert #(200, _) = call(turn, "events", key, body)
    Nil
  }
  let ask = fn(key) {
    let body = support.model_body(support.model)
    let assert #(200, _) = call(turn, "model-calls", key, body)
    Nil
  }
  record("e-1", [
    event("system", [#("text", said.system)]),
    event("user", [#("text", said.question)]),
  ])
  ask("model-1")
  let calls = [#("call-1", "atlas.read"), #("call-2", said.invented)]
  record("e-2", [reply(said, said.private_draft, calls)])
  record("e-3", [event("started", [#("call_id", "call-1")])])
  record("e-4", [
    event("tool_result", [#("call_id", "call-1"), #("content", said.result)]),
    event("tool_result", [#("call_id", "call-2"), #("content", "no such tool")]),
  ])
  ask("model-2")
  let shown =
    dict.from_list([
      #("request_id", audit.Code(turn.id <> "/model-2")),
      #(reply_text.part_fact, audit.Number(1)),
    ])
  let assert Ok(Nil) =
    audit.record(context.database, audit.Event(turn.id, reply_text.kind, shown))
  record("e-5", [reply(said, said.answer, [])])
  let #(document, source) = support.document(context)
  let read = support.tool_body("atlas.read", document)
  let assert #(200, _) = call(turn, "tool-calls", "t-1", read)
  let body =
    support.finish_body(document, support.first_sessions(source))
    |> list.key_set("private_draft", json.string(said.private_draft))
  let assert #(200, _) = call(turn, "finish", "f-1", body)
  turn
}

/// It ends while nobody knows whether the provider did the work.
pub fn with_an_unknown_price(context: Context) -> Turn {
  let provider =
    models.provider(fn(_) {
      Error(models.Interrupted(failure: models.Lost("timeout")))
    })
  // One send, without any retries: one call, one span.
  let assert Ok(retry) = models.retry_policy(1, 1, 1000, 620_000)
  let context = Context(..context, provider: Some(provider), retry:)
  let turn = support.claimed(context, support.fresh("traced"))
  let call = direct(context)
  let body = support.model_body(support.model)
  let assert #(502, _) = call(turn, "model-calls", "model-1", body)
  let failed = [#("code", json.string("model_unknown"))]
  let assert #(200, _) = call(turn, "fail", "f-1", failed)
  turn
}

/// Other tests leave ended turns, whose leases would run out during a test.
pub fn forget_others(database: pog.Connection) -> Nil {
  case audit.take_ended_turn(database) {
    Ok(Some(turn_id)) -> {
      let assert Ok(Nil) = audit.mark_exported(database, turn_id)
      forget_others(database)
    }
    Ok(None) -> Nil
    Error(_) -> panic as "the ended turns cannot be read"
  }
}

pub fn exporter(
  database: pog.Connection,
  texts: Texts,
  post: collector.Post,
) -> Exporter {
  Exporter(database:, texts:, post:, now: timestamp.system_time)
}

/// What the pass did with these turns, in order.
pub fn fates(pass: Pass, turns: List(Turn)) -> List(exporter.Fate) {
  let ids = list.map(turns, fn(turn) { turn.id })
  list.filter_map(pass.turns, fn(turn) {
    case list.contains(ids, turn.0) {
      True -> Ok(turn.1)
      False -> Error(Nil)
    }
  })
}

/// A real receiver. It hands over each body with the subject that takes the
/// status of its answer, and until then the sender waits.
pub fn receiver(
  requests: Subject(#(String, Subject(Int))),
) -> #(String, process.Pid) {
  let ports = process.new_subject()
  let handler = fn(received: request.Request(mist.Connection)) {
    let assert http.Post = received.method
    let assert "/v1/traces" = received.path
    let assert Ok("application/json") =
      request.get_header(received, "content-type")
    let assert Ok(read) = mist.read_body(received, 10_000_000)
    let assert Ok(body) = bit_array.to_string(read.body)
    let answers = process.new_subject()
    process.send(requests, #(body, answers))
    let assert Ok(status) = process.receive(answers, within: 60_000)
    response.new(status) |> response.set_body(mist.Bytes(bytes_tree.new()))
  }
  let assert Ok(server) =
    mist.new(handler)
    |> mist.bind("127.0.0.1")
    |> mist.port(0)
    |> mist.after_start(fn(port, _, _) { process.send(ports, port) })
    |> mist.start
  let assert Ok(port) = process.receive(ports, 5000)
  #("http://127.0.0.1:" <> int.to_string(port) <> "/v1/traces", server.pid)
}

/// Runs a pass against a receiver that takes everything, and gives the bodies
/// that arrived.
pub fn received(
  database: pog.Connection,
  texts: Texts,
) -> #(Pass, List(String)) {
  let requests = process.new_subject()
  let passes = process.new_subject()
  let #(url, server) = receiver(requests)
  let exporter = exporter.configured(database, Settings(url:, texts:))
  process.spawn(fn() { process.send(passes, exporter.pass(exporter)) })
  let outcome = take(requests, passes, [])
  process.unlink(server)
  process.send_exit(server)
  outcome
}

fn take(
  requests: Subject(#(String, Subject(Int))),
  passes: Subject(Pass),
  bodies: List(String),
) -> #(Pass, List(String)) {
  let next =
    process.new_selector()
    |> process.select_map(requests, Ok)
    |> process.select_map(passes, Error)
    |> process.selector_receive(20_000)
  case next {
    Ok(Ok(#(body, answer))) -> {
      process.send(answer, 200)
      take(requests, passes, [body, ..bodies])
    }
    Ok(Error(pass)) -> #(pass, list.reverse(bodies))
    Error(Nil) -> panic as "the exporter neither sends nor ends"
  }
}

/// The spans of each trace of this turn.
pub fn traces_of(bodies: List(String), turn: Turn) -> List(List(Span)) {
  list.map(bodies, synthetic.spans)
  |> list.filter(fn(spans) {
    let assert [root, ..] = spans
    synthetic.attribute(root, "kumonren.turn.id") == Some(turn.id)
  })
}
