//// Sends OTLP traces to an operator's Langfuse project.

import gleam/bit_array
import gleam/crypto
import gleam/option.{None}
import gleam/result
import gleam/string
import gleam/time/timestamp
import hub/collector
import hub/langfuse_settings.{type Destination}
import hub/trace_wire as wire

/// Shorter than the lease of an ended turn, as for a generic receiver.
const timeout_ms = 10_000

pub fn post(destination: Destination) -> collector.Post {
  let #(base, public_key, secret_key) =
    langfuse_settings.credentials(destination)
  let auth = <<public_key:utf8, ":":utf8, secret_key:utf8>>
  collector.otlp_http(
    base <> "/api/public/otel/v1/traces",
    [
      #("authorization", "Basic " <> bit_array.base64_encode(auth, True)),
      #("x-langfuse-ingestion-version", "4"),
    ],
    timeout_ms,
  )
}

/// One synthetic trace, without reading the database. An accepted HTTP
/// response is not evidence that the trace was indexed or can be viewed.
pub fn check(
  destination: Destination,
) -> Result(String, collector.SendFailure) {
  let now = timestamp.system_time()
  let trace_id = random_id(16)
  let check =
    wire.Span(
      name: "kumonren.langfuse.setup",
      kind: wire.internal,
      started: now,
      ended: now,
      attributes: [],
      failed: False,
    )
  let body = wire.body([wire.span(trace_id, random_id(8), None, check)])
  post(destination)(body) |> result.replace(trace_id)
}

fn random_id(bytes: Int) -> String {
  let size = bytes * 8
  case crypto.strong_random_bytes(bytes) {
    <<0:size(size)>> -> random_id(bytes)
    id -> bit_array.base16_encode(id) |> string.lowercase
  }
}
