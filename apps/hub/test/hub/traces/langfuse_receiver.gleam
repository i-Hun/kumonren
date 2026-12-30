//// A loopback HTTP receiver for trace transport tests.

import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/atom
import gleam/erlang/process.{type Subject}
import gleam/http.{type Method}
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/list
import gleam/string
import mist

pub type Received {
  Received(
    method: Method,
    path: String,
    headers: List(#(String, String)),
    body: String,
  )
}

pub type Reply {
  Reply(status: Int, headers: List(#(String, String)), body: String)
}

pub fn with_receiver(
  reply: fn(Received) -> Reply,
  run: fn(String, Subject(Received)) -> a,
) -> a {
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
  let outcome = run("http://127.0.0.1:" <> int.to_string(port), requests)
  process.unlink(server.pid)
  process.send_abnormal_exit(server.pid, atom.create("shutdown"))
  outcome
}

pub fn json_reply(body: String) -> Reply {
  Reply(200, [#("content-type", "application/json")], body)
}

pub const webhook_job =
  "{\"id\":\"123\",\"name\":\"webhook-job\",\"queueQualifiedName\":\"bull:webhook-queue\",\"data\":{\"event\":\"example\"}}"

/// The job returned by Langfuse 4.107.0 when the trace is queued.
pub const otel_job_fields =
  "\"id\":\"123\",\"name\":\"otel-ingestion-job\",\"queueQualifiedName\":\"bull:otel-ingestion-queue\",\"data\":"
  <> "{\"id\":\"f5087971-7dc6-4497-9c46-f11254865534\",\"name\":\"otel-ingestion-job\",\"timestamp\":\"2026-07-31T12:00:00.000Z\",\"payload\":"
  <> "{\"authCheck\":{\"validKey\":true,\"scope\":{\"orgId\":\"org-test\",\"projectId\":\"project-test\"}},\"data\":"
  <> "{\"fileKey\":\"otel/project-test/2026/07/31/receipt.json\",\"publicKey\":\"pk-test\"},\"ingestionVersion\":\"4\",\"sdkName\":\"opentelemetry\",\"sdkVersion\":\"1.0.0\"}}"

pub fn otel_job_with(old: String, new: String) -> String {
  "{" <> string.replace(otel_job_fields, each: old, with: new) <> "}"
}

pub fn malformed_otel_jobs() -> List(String) {
  let variants = [
    #("\"id\":\"123\",", ""),
    #("\"id\":\"123\"", "\"id\":\"\""),
    #("\"name\":\"otel-ingestion-job\",\"queue", "\"name\":1,\"queue"),
    #(
      "\"name\":\"otel-ingestion-job\",\"queue",
      "\"name\":\"webhook-job\",\"queue",
    ),
    #("bull:otel-ingestion-queue", ""),
    #("bull:otel-ingestion-queue", "bull:webhook-queue"),
    #("bull:otel-ingestion-queue", ":otel-ingestion-queue"),
    #("bull:otel-ingestion-queue", "otel-ingestion-queue"),
    #("bull:otel-ingestion-queue", "deployment:prod:webhook-queue"),
    #("bull:otel-ingestion-queue", "bull:otel-ingestion-queue:2"),
    #("bull:otel-ingestion-queue", "bull:otel-ingestion-queue-2x"),
    #("bull:otel-ingestion-queue", "bull:otel-ingestion-queue-0"),
    #("bull:otel-ingestion-queue", "bull:otel-ingestion-queue-01"),
    #(
      "bull:otel-ingestion-queue",
      "{otel-ingestion-queue-1}:otel-ingestion-queue-2",
    ),
    #(
      "bull:otel-ingestion-queue",
      "{deployment:prod:otel-ingestion-queue-1}:otel-ingestion-queue-2",
    ),
    #(
      "bull:otel-ingestion-queue",
      "{deployment:prodotel-ingestion-queue-2}:otel-ingestion-queue-2",
    ),
    #("bull:otel-ingestion-queue", "{}:otel-ingestion-queue"),
    #("bull:otel-ingestion-queue", "{deployment:otel-ingestion-queue"),
    #(
      "bull:otel-ingestion-queue",
      "{deployment:otel-ingestion-queue}}:otel-ingestion-queue",
    ),
    #(
      "bull:otel-ingestion-queue",
      "{:otel-ingestion-queue}:otel-ingestion-queue",
    ),
    #("\"otel-ingestion-job\",\"timestamp\"", "\"webhook-job\",\"timestamp\""),
    #("\"payload\"", "\"otherPayload\""),
    #(
      "\"fileKey\":\"otel/project-test/2026/07/31/receipt.json\"",
      "\"fileKey\":\"\"",
    ),
    #("\"pk-test\"", "null"),
    #("\"validKey\":true", "\"validKey\":false"),
    #("\"validKey\":true", "\"validKey\":\"true\""),
    #("\"org-test\"", "\"\""),
    #("\"projectId\":\"project-test\"", "\"otherId\":\"project-test\""),
    #("\"ingestionVersion\":\"4\"", "\"ingestionVersion\":4"),
    #("\"ingestionVersion\":\"4\"", "\"ingestionVersion\":\"3\""),
  ]
  [
    webhook_job,
    "{\"id\":\"123\",\"name\":\"otel-ingestion-job\",\"queueQualifiedName\":\"bull:otel-ingestion-queue\",\"data\":{}}",
    "{\"id\":\"123\",\"name\":\"otel-ingestion-job\",\"queueQualifiedName\":\"bull:otel-ingestion-queue\",\"data\":{\"name\":\"otel-ingestion-job\",\"payload\":{}}}",
    "{\"id\":\"123\",\"name\":\"otel-ingestion-job\",\"queueQualifiedName\":\"bull:otel-ingestion-queue\",\"data\":[]}",
    ..list.map(variants, fn(variant) { otel_job_with(variant.0, variant.1) })
  ]
}
