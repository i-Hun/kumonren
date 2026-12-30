//// One POST of JSON to a receiver that the operator set, for the exports of
//// traces and of the action log.

import ffi
import gleam/bit_array
import gleam/dict.{type Dict}
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/string

pub type Post =
  fn(String) -> Result(Nil, SendFailure)

pub type SendFailure {
  /// No connection, or nobody knows whether it arrived.
  NoAnswer
  Refused(status: Int)
  /// A successful HTTP response explicitly reported rejected OTLP spans.
  PartialRejection
  /// The HTTP response claims success but is not an OTLP or Langfuse acknowledgement.
  InvalidAcknowledgement
}

/// One POST request without a redirect or a repeat. Generic receivers need
/// only return a successful status; their response bodies are ignored.
pub fn http(url: String, timeout_ms: Int) -> Post {
  post(url, [], timeout_ms, fn(_) { Ok(Nil) })
}

/// One authenticated OTLP JSON POST. A trace is accepted only after the
/// receiver acknowledges it without rejecting spans.
pub fn otlp_http(
  url: String,
  headers: List(#(String, String)),
  timeout_ms: Int,
) -> Post {
  let decode_acknowledgement = acknowledgement()
  use #(status, headers, body) <- post(url, headers, timeout_ms)
  case status == 200 && json_content_type(headers) {
    False -> Error(InvalidAcknowledgement)
    True ->
      case json.parse_bits(body, decode_acknowledgement) {
        Ok(0) -> Ok(Nil)
        Ok(_) -> Error(PartialRejection)
        Error(_) -> Error(InvalidAcknowledgement)
      }
  }
}

fn json_content_type(headers: List(#(String, String))) -> Bool {
  case list.key_find(headers, "content-type") {
    Error(Nil) -> False
    Ok(value) -> {
      let media_type = case string.split_once(value, on: ";") {
        Ok(#(media_type, _)) -> media_type
        Error(Nil) -> value
      }
      media_type |> string.trim |> string.lowercase == "application/json"
    }
  }
}

fn acknowledgement() -> decode.Decoder(Int) {
  use fields <- decode.then(object())
  case dict.size(fields), dict.has_key(fields, "partialSuccess") {
    0, _ -> decode.success(0)
    1, True -> decode.at(["partialSuccess"], partial_success())
    _, _ -> {
      use _ <- decode.then(queued_job(fields))
      use count <- decode.optional_field("partialSuccess", 0, partial_success())
      decode.success(count)
    }
  }
}

fn object() -> decode.Decoder(Dict(String, decode.Dynamic)) {
  decode.dict(decode.string, decode.dynamic)
}

const otel_job = "otel-ingestion-job"

fn queued_job(fields: Dict(String, decode.Dynamic)) -> decode.Decoder(Nil) {
  // Langfuse returns the BullMQ job from publishToOtelIngestionQueue.
  case only_fields(fields, job_field) {
    False -> decode.failure(Nil, "OTLP response or Langfuse ingestion job")
    True -> {
      use _ <- decode.field("id", nonempty_string())
      use _ <- decode.field("name", exact_string(otel_job))
      use queue <- decode.field("queueQualifiedName", decode.string)
      use _ <- decode.subfield(["data", "name"], exact_string(otel_job))
      use _ <- decode.subfield(["data", "payload"], ingestion_payload())
      case otel_queue(queue) {
        True -> decode.success(Nil)
        False -> decode.failure(Nil, "Langfuse OTLP queue")
      }
    }
  }
}

fn ingestion_payload() -> decode.Decoder(Nil) {
  use _ <- decode.field("ingestionVersion", exact_string("4"))
  use _ <- decode.subfield(["data", "fileKey"], nonempty_string())
  use _ <- decode.subfield(["data", "publicKey"], nonempty_string())
  use _ <- decode.subfield(["authCheck", "scope", "orgId"], nonempty_string())
  use _ <- decode.subfield(
    ["authCheck", "scope", "projectId"],
    nonempty_string(),
  )
  use valid <- decode.subfield(["authCheck", "validKey"], decode.bool)
  case valid {
    True -> decode.success(Nil)
    False -> decode.failure(Nil, "successful Langfuse key check")
  }
}

fn exact_string(expected: String) -> decode.Decoder(Nil) {
  use got <- decode.then(decode.string)
  case got == expected {
    True -> decode.success(Nil)
    False -> decode.failure(Nil, expected)
  }
}

fn otel_queue(qualified: String) -> Bool {
  let bytes = bit_array.from_string(qualified)
  // The standalone prefix and the cluster hash tag can both contain colons.
  otel_queue_at_last_colon(bytes, bit_array.byte_size(bytes))
}

fn otel_queue_at_last_colon(qualified: BitArray, offset: Int) -> Bool {
  case qualified {
    <<namespace:bytes-size(offset), 58, queue:bytes>> ->
      case bit_array.to_string(namespace), bit_array.to_string(queue) {
        Ok(namespace), Ok(queue) ->
          otel_shard(queue) && otel_namespace(namespace, queue)
        _, _ -> False
      }
    _ if offset > 0 -> otel_queue_at_last_colon(qualified, offset - 1)
    _ -> False
  }
}

fn otel_namespace(namespace: String, queue: String) -> Bool {
  case namespace {
    "" -> False
    "{" <> tag ->
      // Langfuse v4.107.0 uses {queue} or {prefix:queue} in Redis Cluster.
      case string.split_once(tag, on: "}") {
        Ok(#(tag, "")) if tag == queue -> True
        Ok(#(tag, "")) -> {
          let suffix = ":" <> queue
          string.code_unit_size(tag) > string.code_unit_size(suffix)
          && string.ends_with(tag, suffix)
        }
        _ -> False
      }
    _ -> True
  }
}

fn otel_shard(queue: String) -> Bool {
  case queue {
    "otel-ingestion-queue" -> True
    "otel-ingestion-queue-" <> shard ->
      case bit_array.from_string(shard) {
        <<digit, rest:bytes>> if digit >= 49 && digit <= 57 ->
          decimal_digits(rest)
        _ -> False
      }
    _ -> False
  }
}

fn decimal_digits(bytes: BitArray) -> Bool {
  case bytes {
    <<>> -> True
    <<digit, rest:bytes>> if digit >= 48 && digit <= 57 -> decimal_digits(rest)
    _ -> False
  }
}

fn job_field(field: String) -> Bool {
  case field {
    "id"
    | "name"
    | "queueQualifiedName"
    | "data"
    | "attemptsMade"
    | "attemptsStarted"
    | "opts"
    | "priority"
    | "progress"
    | "returnvalue"
    | "stacktrace"
    | "stalledCounter"
    | "timestamp"
    | "partialSuccess" -> True
    _ -> False
  }
}

fn only_fields(
  fields: Dict(String, decode.Dynamic),
  allowed: fn(String) -> Bool,
) -> Bool {
  dict.fold(fields, True, fn(valid, field, _) { valid && allowed(field) })
}

fn nonempty_string() -> decode.Decoder(String) {
  use value <- decode.then(decode.string)
  case value {
    "" -> decode.failure("", "nonempty string")
    _ -> decode.success(value)
  }
}

fn partial_success() -> decode.Decoder(Int) {
  use fields <- decode.then(object())
  case
    only_fields(fields, fn(key) {
      key == "rejectedSpans" || key == "errorMessage"
    })
  {
    False -> decode.failure(0, "OTLP partial success")
    True -> {
      use count <- decode.optional_field("rejectedSpans", 0, rejected_spans())
      use _ <- decode.optional_field("errorMessage", "", decode.string)
      decode.success(count)
    }
  }
}

fn rejected_spans() -> decode.Decoder(Int) {
  use count <- decode.then(decode.one_of(decode.int, [decimal_count()]))
  // The OTLP field is a protobuf int64, and span counts cannot be negative.
  case count >= 0 && count <= 9_223_372_036_854_775_807 {
    True -> decode.success(count)
    False -> decode.failure(0, "nonnegative int64 span count")
  }
}

fn decimal_count() -> decode.Decoder(Int) {
  use value <- decode.then(decode.string)
  let invalid = decode.failure(0, "unsigned decimal span count")
  case bit_array.from_string(value) {
    <<digit, _:bytes>> if digit >= 48 && digit <= 57 ->
      case int.parse(value) {
        Ok(count) -> decode.success(count)
        Error(Nil) -> invalid
      }
    _ -> invalid
  }
}

fn post(
  url: String,
  headers: List(#(String, String)),
  timeout_ms: Int,
  accepted: fn(ffi.HttpReply) -> Result(Nil, SendFailure),
) -> Post {
  let headers = [#("connection", "close"), ..headers]
  fn(body) {
    case
      ffi.http_post(
        url:,
        headers:,
        content_type: "application/json",
        body: bit_array.from_string(body),
        timeout_ms:,
      )
    {
      Ok(#(status, _, _) as reply) if status >= 200 && status < 300 ->
        accepted(reply)
      Ok(#(status, _, _)) -> Error(Refused(status))
      Error(ffi.HttpTimeout)
      | Error(ffi.HttpTls)
      | Error(ffi.HttpUnreachable)
      | Error(ffi.HttpBroken) -> Error(NoAnswer)
    }
  }
}
