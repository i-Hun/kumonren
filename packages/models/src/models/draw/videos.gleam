//// Adapter of the drawer for videos: one description to an OpenAI-compatible
//// server, such as `https://host/v1`. The server makes the video in the
//// background, so the adapter asks for its state until it is ready and then
//// takes the file from the same server. No address in an answer is fetched.

import ffi
import gleam/bit_array
import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/erlang/process
import gleam/http/request.{type Request}
import gleam/int
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri
import models/domain
import models/outbound
import models/ports
import models/video as video_file

/// The longest wait for one answer of the server.
const answer_ms = 60_000

/// Bytes of an answer about a video.
const state_limit = 1_000_000

const id_limit = 500

/// So many looks may find no video yet: a server may give the id before it can
/// be asked about.
const unknown_looks = 6

/// The `send` of a drawer. `timeout_ms` is for the whole video. Nothing is sent
/// here, so a wrong key shows only later.
pub fn sender(
  url url: String,
  key key: String,
  model model: String,
  timeout_ms timeout_ms: Int,
  poll_ms poll_ms: Int,
) -> Result(fn(String) -> Result(BitArray, ports.Interrupted), outbound.Invalid) {
  use videos <- result.map(outbound.request(
    url:,
    key:,
    timeout_ms:,
    path: "/videos",
  ))
  fn(prompt) {
    let until = ffi.monotonic_ms() + timeout_ms
    {
      use id <- result.try(start(videos, model, prompt, until))
      let video =
        request.set_path(videos, videos.path <> "/" <> uri.percent_encode(id))
      // From here on the server may make and bill the video, so no failure of a
      // look proves that it was free.
      wait(video, until, poll_ms, unknown_looks)
      |> result.map_error(fn(failure) {
        domain.Lost(domain.failure_code(failure))
      })
    }
    |> result.map_error(ports.Interrupted)
  }
}

/// The only paid request. It is never repeated.
fn start(
  videos: Request(String),
  model: String,
  prompt: String,
  until: Int,
) -> Result(String, domain.Failure) {
  let body =
    json.object([
      #("model", json.string(model)),
      #("prompt", json.string(prompt)),
    ])
    |> json.to_string
  use reply <- result.try(outbound.send(
    videos,
    content_type: "application/json",
    body: bit_array.from_string(body),
    timeout_ms: left(until),
  ))
  case reply {
    #(200, _, answer) | #(201, _, answer) | #(202, _, answer) -> {
      use id <- result.try(read(answer, decode.at(["id"], decode.string)))
      case id == "." || id == ".." || string.length(id) > id_limit || id == "" {
        True -> Error(domain.Lost("invalid_reply"))
        False -> Ok(id)
      }
    }
    _ -> Error(outbound.refusal(reply))
  }
}

/// Reading costs nothing, so a read that failed for a moment is repeated. Once
/// the server knew the video, or after `unknown` looks, a 404 is final.
fn wait(
  video: Request(String),
  until: Int,
  poll_ms: Int,
  unknown: Int,
) -> Result(BitArray, domain.Failure) {
  let looked = ready(video, until)
  let again = case looked {
    Ok(found) -> found == None
    Error(failure) -> passing(failure, unknown)
  }
  let unknown = case looked {
    Ok(_) -> 0
    Error(_) -> unknown - 1
  }
  case looked, again {
    Ok(Some(content)), _ -> Ok(content)
    Error(failure), False -> Error(failure)
    _, _ -> {
      let rest = until - ffi.monotonic_ms()
      use <- bool.guard(rest <= poll_ms, Error(domain.Lost("timeout")))
      process.sleep(poll_ms)
      wait(video, until, poll_ms, unknown)
    }
  }
}

/// The video, or `None` while the server works on it.
fn ready(
  video: Request(String),
  until: Int,
) -> Result(Option(BitArray), domain.Failure) {
  use answer <- result.try(get(video, state_limit, until))
  use state <- result.try(read(answer, decode.at(["status"], decode.string)))
  case state {
    "completed" ->
      request.set_path(video, video.path <> "/content")
      |> get(video_file.byte_limit, until)
      |> result.map(Some)
    "failed" | "cancelled" | "canceled" | "expired" ->
      Error(domain.Lost("video_failed"))
    _ -> Ok(None)
  }
}

fn get(
  from: Request(String),
  limit: Int,
  until: Int,
) -> Result(BitArray, domain.Failure) {
  use #(status, body) <- result.try(outbound.get(
    from,
    limit:,
    timeout_ms: left(until),
  ))
  case status {
    200 -> Ok(body)
    _ -> Error(domain.Refused(status:, wait: domain.NotAsked))
  }
}

fn left(until: Int) -> Int {
  int.clamp(until - ffi.monotonic_ms(), min: 1, max: answer_ms)
}

fn passing(failure: domain.Failure, unknown: Int) -> Bool {
  case failure {
    domain.NotConnected -> True
    domain.Refused(status:, ..) ->
      status == 408
      || status == 429
      || status >= 500
      || { status == 404 && unknown > 0 }
    domain.Lost(code:) -> code == "timeout" || code == "connection"
    domain.ContextOverflow | domain.Unproven(..) | domain.Unusable(..) -> False
  }
}

fn read(answer: BitArray, decoder: Decoder(a)) -> Result(a, domain.Failure) {
  json.parse_bits(answer, decoder)
  |> result.replace_error(domain.Lost("invalid_reply"))
}
