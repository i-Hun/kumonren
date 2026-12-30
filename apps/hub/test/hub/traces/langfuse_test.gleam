//// The authenticated and generic transports against an actual HTTP receiver.

import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/atom
import gleam/erlang/process.{type Subject}
import gleam/http.{type Method}
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gleam/time/timestamp
import hub/collector
import hub/langfuse
import hub/langfuse_settings
import hub/support
import hub/traces/ended_turns
import hub/traces/exporter
import hub/traces/settings
import hub/traces/synthetic
import mist

const traces_path = "/api/public/otel/v1/traces"

const public_key = "pk-test"

const secret_key = "sk-test:data"

const authorization = "Basic cGstdGVzdDpzay10ZXN0OmRhdGE="

const partial_body =
  "{\"partialSuccess\":{\"rejectedSpans\":\"1\",\"errorMessage\":\"sk-test:data\"}}"

type Received {
  Received(
    method: Method,
    path: String,
    headers: List(#(String, String)),
    body: String,
  )
}

type Reply {
  Reply(status: Int, headers: List(#(String, String)), body: String)
}

fn with_receiver(
  reply: fn(Received) -> Reply,
  run: fn(String, Subject(Received)) -> Nil,
) -> Nil {
  let ports = process.new_subject()
  let requests = process.new_subject()
  let handler = fn(incoming: request.Request(mist.Connection)) {
    let assert Ok(read) = mist.read_body(incoming, 100_000)
    let assert Ok(body) = bit_array.to_string(read.body)
    let received =
      Received(incoming.method, incoming.path, incoming.headers, body)
    process.send(requests, received)
    let Reply(status, headers, body) = reply(received)
    response.new(status)
    |> response.set_body(mist.Bytes(bytes_tree.from_string(body)))
    |> response.set_header("content-type", "application/json")
    |> list.fold(headers, _, fn(response, header) {
      response.set_header(response, header.0, header.1)
    })
  }
  let assert Ok(server) =
    mist.new(handler)
    |> mist.bind("127.0.0.1")
    |> mist.port(0)
    |> mist.after_start(fn(port, _, _) { process.send(ports, port) })
    |> mist.start
  let assert Ok(port) = process.receive(ports, within: 1000)
  run("http://127.0.0.1:" <> int.to_string(port), requests)
  process.unlink(server.pid)
  process.send_abnormal_exit(server.pid, atom.create("shutdown"))
}

pub fn authenticated_partial_rejection_is_redacted_without_changing_generic_test() -> Nil {
  use base, requests <- with_receiver(fn(_) { Reply(200, [], partial_body) })
  let url = base <> traces_path
  let headers = [#("authorization", authorization)]
  assert collector.otlp_http(url, headers, 1000)("{}")
    == Error(collector.PartialRejection)
  assert collector.http(url, 1000)("{}") == Ok(Nil)
  let assert Ok(authenticated) = process.receive(requests, within: 0)
  let assert Ok(generic) = process.receive(requests, within: 0)
  assert authenticated.method == http.Post
  assert generic.method == http.Post
  assert authenticated.path == traces_path
  assert generic.path == traces_path
  assert authenticated.body == "{}"
  assert generic.body == "{}"
  assert request_header(authenticated, "authorization") == Some(authorization)
  assert request_header(generic, "authorization") == None
  assert request_header(generic, "x-langfuse-ingestion-version") == None
}

fn request_header(got: Received, key: String) -> Option(String) {
  list.key_find(got.headers, key) |> option.from_result
}

fn receive_langfuse(requests: Subject(Received)) -> String {
  let assert Ok(got) = process.receive(requests, within: 0)
  assert got.method == http.Post
  assert got.path == traces_path
  assert request_header(got, "authorization") == Some(authorization)
  assert request_header(got, "content-type") == Some("application/json")
  assert request_header(got, "x-langfuse-ingestion-version") == Some("4")
  assert process.receive(requests, within: 0) == Error(Nil)
  assert !string.contains(got.body, public_key)
  assert !string.contains(got.body, secret_key)
  got.body
}

fn check(base: String) -> Result(String, collector.SendFailure) {
  let assert Ok(destination) =
    langfuse_settings.validate(base, public_key, secret_key)
  langfuse.check(destination)
}

pub fn a_setup_check_posts_only_a_synthetic_span_test() -> Nil {
  use base, requests <- with_receiver(fn(_) { Reply(202, [], "") })
  let before = nanos(timestamp.system_time())
  let assert Ok(trace_id) = check(base <> "/")
  let after = nanos(timestamp.system_time())
  let assert [span] = synthetic.spans(receive_langfuse(requests))
  assert span.trace_id == trace_id
  assert span.parent == None
  assert span.name == "kumonren.langfuse.setup"
  assert span.started >= before
  assert span.ended >= span.started
  assert span.ended <= after
  assert_otlp_id(trace_id, 16)
  assert_otlp_id(span.span_id, 8)
  let assert Ok(another_id) = check(base)
  let assert [another] = synthetic.spans(receive_langfuse(requests))
  assert another.trace_id == another_id
  assert another_id != trace_id
  assert another.span_id != span.span_id
  assert_otlp_id(another_id, 16)
  assert_otlp_id(another.span_id, 8)
}

fn assert_otlp_id(id: String, bytes: Int) -> Nil {
  assert id == string.lowercase(id)
  let assert Ok(raw) = bit_array.base16_decode(string.uppercase(id))
  assert bit_array.byte_size(raw) == bytes
  assert id != string.repeat("0", bytes * 2)
}

fn nanos(time: timestamp.Timestamp) -> Int {
  let #(seconds, nanoseconds) = timestamp.to_unix_seconds_and_nanoseconds(time)
  seconds * 1_000_000_000 + nanoseconds
}

pub fn a_redirect_does_not_forward_credentials_test() -> Nil {
  use base, requests <- with_receiver(fn(got) {
    case got.path == traces_path {
      True -> Reply(307, [#("location", "/redirect-target")], secret_key)
      False -> Reply(200, [], "")
    }
  })
  assert check(base) == Error(collector.Refused(307))
  let _ = receive_langfuse(requests)
  Nil
}

pub fn retry_after_does_not_send_a_second_request_test() -> Nil {
  use base, requests <- with_receiver(fn(_) {
    Reply(503, [#("retry-after", "0")], secret_key)
  })
  assert check(base) == Error(collector.Refused(503))
  let _ = receive_langfuse(requests)
  Nil
}

pub fn bad_credentials_return_only_the_status_test() -> Nil {
  use base, requests <- with_receiver(fn(_) {
    Reply(401, [#("x-echo", authorization)], secret_key)
  })
  assert check(base) == Error(collector.Refused(401))
  let _ = receive_langfuse(requests)
  Nil
}

pub fn a_dropped_connection_produces_no_answer_test() -> Nil {
  use base, requests <- with_receiver(fn(_) {
    process.send_exit(process.self())
    Reply(200, [], "")
  })
  assert check(base) == Error(collector.NoAnswer)
  let _ = receive_langfuse(requests)
  Nil
}

pub fn a_setup_check_reports_explicit_partial_rejection_test() -> Nil {
  use base, requests <- with_receiver(fn(_) {
    Reply(
      200,
      [],
      "{\"partialSuccess\":{\"rejectedSpans\":1,\"errorMessage\":\""
        <> secret_key
        <> "\"}}",
    )
  })
  assert check(base) == Error(collector.PartialRejection)
  let _ = receive_langfuse(requests)
  Nil
}

pub fn a_warning_with_no_rejections_is_still_accepted_test() -> Nil {
  use base, requests <- with_receiver(fn(_) {
    Reply(
      200,
      [],
      "{\"partialSuccess\":{\"rejectedSpans\":\"0\",\"errorMessage\":\""
        <> secret_key
        <> "\"}}",
    )
  })
  let assert Ok(_) = check(base)
  let _ = receive_langfuse(requests)
  Nil
}

pub fn an_ended_turn_goes_to_langfuse_without_text_even_when_opted_in_test() -> Nil {
  use database <- support.with_database
  ended_turns.forget_others(database)
  let context = ended_turns.hub(database)
  let turn =
    ended_turns.done(
      context,
      ended_turns.direct(context),
      ended_turns.Said(
        system: "marker-system",
        question: "marker-question",
        reasoning: "marker-reasoning",
        arguments: "{\"q\":\"marker-arguments\"}",
        invented: "marker-tool",
        result: "marker-result",
        answer: "marker-answer",
        private_draft: "marker-draft",
      ),
    )
  use base, requests <- with_receiver(fn(_) { Reply(200, [], "{}") })
  let assert Ok(Some(destination)) =
    settings.read(fn(name) {
      case name {
        "KUMONREN_TRACES_TEXTS" -> Some("on")
        _ if name == langfuse_settings.url_name -> Some(base)
        _ if name == langfuse_settings.public_key_name -> Some(public_key)
        _ if name == langfuse_settings.secret_key_name -> Some(secret_key)
        _ -> None
      }
    })
  let exporter = exporter.configured(database, destination)
  let pass = exporter.pass(exporter)
  assert pass.end == exporter.NothingWaits
  assert ended_turns.fates(pass, [turn]) == [exporter.Sent]
  let body = receive_langfuse(requests)
  let assert [[root, _, last, tool, _]] = ended_turns.traces_of([body], turn)
  assert root.name == "invoke_agent"
  assert last.name == "chat " <> support.model
  assert tool.name == "execute_tool atlas.read"
  assert synthetic.attribute(root, "gen_ai.input.messages") == None
  assert synthetic.attribute(last, "gen_ai.output.messages") == None
  assert synthetic.attribute(tool, "gen_ai.tool.call.arguments") == None
  assert synthetic.attribute(tool, "gen_ai.tool.call.result") == None
  assert !string.contains(body, "marker-")
}
