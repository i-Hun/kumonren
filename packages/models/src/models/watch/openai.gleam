//// Adapter of the watcher: one chat completion of an OpenAI-compatible server,
//// such as `https://host/v1`, with the video in it as a data URL.

import gleam/bit_array
import gleam/bool
import gleam/dynamic/decode
import gleam/http/request.{type Request}
import gleam/json
import gleam/result
import models/domain
import models/outbound
import models/ports
import models/watch/handler.{type Question}

const answer_limit = 1_000_000

/// The `send` of a watcher. Nothing is sent here, so a wrong key shows only
/// later.
pub fn sender(
  url url: String,
  key key: String,
  model model: String,
  timeout_ms timeout_ms: Int,
) -> Result(fn(Question) -> Result(String, ports.Interrupted), outbound.Invalid) {
  use request <- result.map(outbound.request(
    url:,
    key:,
    timeout_ms:,
    path: "/chat/completions",
  ))
  fn(question) {
    send(request, model, question, timeout_ms)
    |> result.map_error(ports.Interrupted)
  }
}

fn send(
  request: Request(String),
  model: String,
  question: Question,
  timeout_ms: Int,
) -> Result(String, domain.Failure) {
  let url =
    "data:"
    <> question.media_type
    <> ";base64,"
    <> bit_array.base64_encode(question.content, True)
  let part = fn(kind, value) {
    json.object([#("type", json.string(kind)), #(kind, value)])
  }
  let content =
    json.preprocessed_array([
      part("text", json.string(question.text)),
      part("video_url", json.object([#("url", json.string(url))])),
    ])
  let message =
    json.object([#("role", json.string("user")), #("content", content)])
  let body =
    json.object([
      #("model", json.string(model)),
      #("messages", json.preprocessed_array([message])),
    ])
    |> json.to_string
  use #(status, _, answer) <- result.try(outbound.send(
    request,
    content_type: "application/json",
    body: bit_array.from_string(body),
    timeout_ms:,
  ))
  case status {
    200 -> text(answer)
    _ -> Error(domain.Refused(status:, wait: domain.NotAsked))
  }
}

fn text(answer: BitArray) -> Result(String, domain.Failure) {
  use <- bool.guard(
    bit_array.byte_size(answer) > answer_limit,
    Error(domain.Lost("reply_too_large")),
  )
  let content = decode.at(["message", "content"], decode.string)
  case json.parse_bits(answer, decode.at(["choices"], decode.list(content))) {
    Ok([text, ..]) -> Ok(text)
    Ok([]) | Error(_) -> Error(domain.Lost("invalid_reply"))
  }
}
