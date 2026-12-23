//// Behaviour of the OpenAI-compatible adapter against a fake server that
//// speaks real HTTP on this computer.

import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/process.{type Subject}
import gleam/http/request.{type Request}
import gleam/http/response
import gleam/list
import gleam/string
import mist
import models
import models/domain
import models/ports
import shellout
import simplifile

const input =
  "{\"messages\":[{\"role\":\"user\",\"content\":\"hi\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"atlas.read\",\"description\":\"Read\",\"parameters\":{\"type\":\"object\"}}}]}"

const reply =
  "{\"model\":\"model-b\",\"choices\":[{\"message\":{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"c1\",\"type\":\"function\",\"function\":{\"name\":\"atlas_read\",\"arguments\":\"{}\"}}]}}],\"usage\":{\"prompt_tokens\":5,\"completion_tokens\":7}}"

type Seen {
  Seen(path: String, authorization: String, body: String)
}

/// Serves every request with the same status, headers and body.
fn serve(
  seen: Subject(Seen),
  status: Int,
  headers: List(#(String, String)),
  body: String,
  delay_ms: Int,
) -> Int {
  let port = process.new_subject()
  let assert Ok(_) =
    mist.new(handler(seen, status, headers, body, delay_ms))
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let assert Ok(number) = process.receive(port, within: 5000)
  number
}

fn handler(
  seen: Subject(Seen),
  status: Int,
  headers: List(#(String, String)),
  body: String,
  delay_ms: Int,
) -> fn(Request(mist.Connection)) -> response.Response(mist.ResponseData) {
  fn(received: Request(mist.Connection)) {
    let assert Ok(read) = mist.read_body(received, 100_000)
    let assert Ok(text) = bit_array.to_string(read.body)
    let assert Ok(key) = request.get_header(read, "authorization")
    process.send(seen, Seen(read.path, key, text))
    process.sleep(delay_ms)
    let answer =
      response.new(status)
      |> response.set_body(mist.Bytes(bytes_tree.from_string(body)))
    list.fold(headers, answer, fn(answer, header) {
      response.set_header(answer, header.0, header.1)
    })
  }
}

fn call(
  url: String,
  timeout_ms: Int,
) -> Result(domain.Answer, ports.Interrupted) {
  call_with(url, timeout_ms, input)
}

fn call_with(
  url: String,
  timeout_ms: Int,
  input: String,
) -> Result(domain.Answer, ports.Interrupted) {
  let assert Ok(provider) =
    models.openai_provider(url:, key: "secret-key", timeout_ms:)
  provider.send(ports.Request(
    request_id: "r-1",
    route: "model-a",
    input:,
    max_output_tokens: 100,
  ))
}

fn local(port: Int) -> String {
  "http://127.0.0.1:" <> string.inspect(port) <> "/v1/"
}

fn count(seen: Subject(Seen), wait_ms: Int) -> Int {
  case process.receive(seen, within: wait_ms) {
    Ok(_) -> 1 + count(seen, wait_ms)
    Error(Nil) -> 0
  }
}

pub fn the_answer_carries_the_actual_model_and_tokens_test() {
  let seen = process.new_subject()
  let port = serve(seen, 200, [], reply, 0)
  let assert Ok(answer) = call(local(port), 5000)
  assert answer.model == "model-b"
  assert answer.input_tokens == 5
  assert answer.output_tokens == 7
  assert answer.output
    == "{\"content\":\"\",\"reasoning\":\"\",\"tool_calls\":[{\"id\":\"c1\",\"name\":\"atlas.read\",\"arguments\":\"{}\"}],\"cut\":false}"
  let assert Ok(sent) = process.receive(seen, within: 0)
  assert sent.path == "/v1/chat/completions"
  assert sent.authorization == "Bearer secret-key"
  assert string.contains(sent.body, "\"model\":\"model-a\"")
  assert string.contains(sent.body, "\"max_tokens\":100")
  assert string.contains(sent.body, "\"name\":\"atlas_read\"")
  assert !string.contains(sent.body, "secret-key")
}

pub fn the_reasoning_of_a_reply_is_kept_test() {
  use #(value, kept) <- list.each([
    #("\"I must read\"", "I must read"),
    #("null", ""),
  ])
  let body =
    string.replace(
      reply,
      "\"content\":null",
      "\"content\":null,\"reasoning_content\":" <> value,
    )
  let port = serve(process.new_subject(), 200, [], body, 0)
  let assert Ok(answer) = call(local(port), 5000)
  assert string.starts_with(
    answer.output,
    "{\"content\":\"\",\"reasoning\":\"" <> kept <> "\",\"tool_calls\":[{",
  )
}

pub fn a_reply_cut_by_the_output_limit_is_marked_test() {
  use #(field, cut) <- list.each([
    #("\"finish_reason\":\"length\",", "true"),
    #("\"finish_reason\":\"stop\",", "false"),
    #("\"finish_reason\":null,", "false"),
    #("", "false"),
  ])
  let body =
    string.replace(reply, "{\"message\"", "{" <> field <> "\"message\"")
  let port = serve(process.new_subject(), 200, [], body, 0)
  let assert Ok(answer) = call(local(port), 5000)
  assert string.ends_with(answer.output, "],\"cut\":" <> cut <> "}")
}

/// An assistant message as the provider gets it.
fn sent_message(fields: String) -> String {
  let seen = process.new_subject()
  let port = serve(seen, 200, [], reply, 0)
  let input =
    "{\"messages\":[{\"role\":\"assistant\",\"content\":\"\"" <> fields <> "}]}"
  let assert Ok(_) = call_with(local(port), 5000, input)
  let assert Ok(sent) = process.receive(seen, within: 0)
  sent.body
}

pub fn the_reasoning_of_a_message_is_sent_back_test() {
  let calls =
    ",\"tool_calls\":[{\"id\":\"c1\",\"type\":\"function\",\"function\":{\"name\":\"read\",\"arguments\":\"{}\"}}]"
  let reasoning = ",\"reasoning_content\":\"I must read\""
  use calls <- list.each(["", calls])
  assert string.contains(
    sent_message(reasoning <> calls),
    reasoning <> calls <> "}]",
  )
  assert !string.contains(sent_message(calls), "reasoning_content")
  let empty = ",\"reasoning_content\":\"\""
  assert !string.contains(sent_message(empty <> calls), "reasoning_content")
}

pub fn a_reply_without_usage_has_no_tokens_test() {
  let body = "{\"model\":\"m\",\"choices\":[{\"message\":{\"content\":\"a\"}}]}"
  let port = serve(process.new_subject(), 200, [], body, 0)
  let assert Ok(answer) = call(local(port), 5000)
  assert answer.input_tokens == 0
}

/// A client that repeats a refused request would pay twice.
pub fn a_refusal_is_sent_once_test() {
  use #(status, headers, wait) <- list.each([
    #(429, [#("retry-after", "1")], domain.AskedMs(1000)),
    #(503, [#("Retry-After", "1")], domain.AskedMs(1000)),
    #(307, [#("location", "/elsewhere")], domain.NotAsked),
  ])
  let seen = process.new_subject()
  let port = serve(seen, status, headers, "secret-key", 0)
  assert call(local(port), 5000)
    == Error(ports.Interrupted(failure: domain.Refused(status:, wait:)))
  assert count(seen, 1500) == 1
}

/// A whole number of seconds within the timer of the BEAM is an ask; anything
/// else, a huge value included, is unreadable.
pub fn retry_after_is_read_as_a_wait_test() {
  use #(value, wait) <- list.each([
    #("1", domain.AskedMs(1000)),
    #(" 7 ", domain.AskedMs(7000)),
    #("0", domain.AskedMs(0)),
    #("4294967", domain.AskedMs(4_294_967_000)),
    #("4294968", domain.Unreadable),
    #("999999999999999999999", domain.Unreadable),
    #("-1", domain.Unreadable),
    #("3.5", domain.Unreadable),
    #("soon", domain.Unreadable),
    #("Wed, 21 Oct 2015 07:28:00 GMT", domain.Unreadable),
  ])
  let port = serve(process.new_subject(), 429, [#("Retry-After", value)], "", 0)
  assert call(local(port), 5000)
    == Error(ports.Interrupted(failure: domain.Refused(status: 429, wait:)))
}

pub fn a_slow_provider_times_out_test() {
  let seen = process.new_subject()
  let port = serve(seen, 200, [], reply, 1000)
  assert call(local(port), 100)
    == Error(ports.Interrupted(failure: domain.Lost("timeout")))
  assert count(seen, 1500) == 1
}

pub fn an_unreadable_reply_is_named_test() {
  use body <- list.each([
    "not json", "{\"model\":\"m\",\"choices\":[]}", "{\"choices\":[]}",
  ])
  let port = serve(process.new_subject(), 200, [], body, 0)
  assert call(local(port), 5000)
    == Error(ports.Interrupted(failure: domain.Lost("invalid_reply")))
}

pub fn a_huge_reply_is_not_decoded_test() {
  let body = string.repeat("1", 1_000_001)
  let port = serve(process.new_subject(), 200, [], body, 0)
  assert call(local(port), 5000)
    == Error(ports.Interrupted(failure: domain.Lost("reply_too_large")))
}

pub fn nobody_listening_is_named_test() {
  assert call("http://127.0.0.1:1/v1", 5000)
    == Error(ports.Interrupted(failure: domain.NotConnected))
}

pub fn an_untrusted_certificate_is_refused_test() {
  let directory = "build/test-tls"
  let assert Ok(Nil) = simplifile.create_directory_all(directory)
  let certificate = directory <> "/certificate.pem"
  let key = directory <> "/key.pem"
  let assert Ok(_) =
    shellout.command(
      run: "openssl",
      with: [
        "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1", "-subj",
        "/CN=localhost", "-addext", "subjectAltName=IP:127.0.0.1", "-keyout",
        key, "-out", certificate,
      ],
      in: ".",
      opt: [],
    )
  let seen = process.new_subject()
  let port = process.new_subject()
  let assert Ok(_) =
    mist.new(handler(seen, 200, [], reply, 0))
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.with_tls(certfile: certificate, keyfile: key)
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let assert Ok(number) = process.receive(port, within: 5000)
  let url = "https://127.0.0.1:" <> string.inspect(number) <> "/v1"
  assert call(url, 5000)
    == Error(ports.Interrupted(failure: domain.Unusable("tls")))
  assert count(seen, 100) == 0
}
