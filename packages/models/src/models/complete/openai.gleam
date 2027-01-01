//// Adapter of the provider port: one request to an OpenAI-compatible endpoint.
//// It never retries: the bridge sends once, follows no redirect
//// and verifies TLS.

import ffi
import gleam/bit_array
import gleam/bool
import gleam/http/request.{type Request}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import models/complete/body
import models/complete/reply.{type Reply}
import models/complete/stream
import models/domain
import models/input
import models/outbound
import models/ports

/// Time on top of the timeout of the client before the call is given up.
pub const grace_ms = outbound.grace_ms

/// Longer than any level that a provider names.
const effort_limit = 16

const effort_characters = "abcdefghijklmnopqrstuvwxyz"

/// A checked address, its key, a time limit, how hard the model should think,
/// `""` for what it does by itself, and the models paid by the plan of a person.
/// Only `endpoint` can build one.
pub opaque type Endpoint {
  Endpoint(
    request: Request(String),
    timeout_ms: Int,
    effort: String,
    plan: List(String),
    /// What the gateway needs to reach the provider, its key among it.
    fields: List(#(String, json.Json)),
  )
}

/// `url` goes up to the version, such as `https://host/v1`. Nothing is sent, so
/// a wrong key shows only later. Which words for `effort` a model takes is its
/// own matter: it refuses the others, and nothing is bought.
pub fn endpoint(
  url url: String,
  key key: String,
  timeout_ms timeout_ms: Int,
  effort effort: String,
  plan plan: List(String),
) -> Result(Endpoint, outbound.Invalid) {
  use request <- result.try(outbound.request(
    url:,
    key:,
    timeout_ms:,
    path: "/chat/completions",
  ))
  let letters = string.to_graphemes(effort)
  use <- bool.guard(
    when: list.length(letters) > effort_limit
      || !list.all(letters, string.contains(effort_characters, _)),
    return: Error(outbound.InvalidEffort),
  )
  let request = request.set_header(request, "content-type", "application/json")
  Ok(Endpoint(request:, timeout_ms:, effort:, plan:, fields: []))
}

/// The same endpoint with these fields in the body of every request.
pub fn with_fields(
  endpoint: Endpoint,
  fields: List(#(String, json.Json)),
) -> Endpoint {
  Endpoint(..endpoint, fields:)
}

/// The provider port over this endpoint. It sends every request once.
pub fn provider(endpoint: Endpoint) -> ports.Provider {
  ports.Provider(send: fn(request) { send(endpoint, request) })
}

fn send(
  endpoint: Endpoint,
  wanted: ports.Request,
) -> Result(domain.Answer, ports.Interrupted) {
  let asked = input.content(wanted.input)
  let plan = list.contains(endpoint.plan, wanted.route)
  use body <- result.try(
    body.encode(
      wanted,
      asked,
      effort: endpoint.effort,
      plan:,
      more: endpoint.fields,
    )
    |> result.replace_error(ports.Interrupted(domain.Unusable("unknown_image"))),
  )
  let http_request = request.set_body(endpoint.request, body)
  // A plan is served as a stream alone, also when nobody watches the text.
  case wanted.show, plan {
    None, False -> {
      use response <- result.try(
        outbound.send(
          request.Request(..http_request, headers: headers(http_request)),
          content_type: "application/json",
          body: bit_array.from_string(http_request.body),
          timeout_ms: endpoint.timeout_ms,
        )
        |> result.map_error(ports.Interrupted),
      )
      use reply <- result.map(read(response))
      reply.answer(reply, asked.tools)
    }
    show, _ -> {
      let watcher = Watcher(route: wanted.route, show:)
      use reply <- result.map(watch(http_request, endpoint.timeout_ms, watcher))
      reply.answer(reply, asked.tools)
    }
  }
}

/// The content type is an argument of its own.
fn headers(http_request: Request(String)) -> List(#(String, String)) {
  list.filter(http_request.headers, fn(header) { header.0 != "content-type" })
}

/// Who sees the text while it arrives. After the first text that could not be
/// shown nobody does, but the answer is paid and is read to its end.
type Watcher {
  Watcher(
    route: String,
    show: Option(fn(String) -> Result(Nil, ports.NotShown)),
  )
}

type Body {
  Unread
  Events(stream.Stream)
  /// The gateway answered with one JSON although a stream was asked for.
  Whole(BitArray)
}

/// The bridge runs the fold in a process of its own, as `dispatch` does it.
fn watch(
  http_request: Request(String),
  timeout_ms: Int,
  watcher: Watcher,
) -> Result(Reply, ports.Interrupted) {
  use answered <- result.try(
    ffi.http_post_stream(
      url: outbound.address(http_request),
      headers: headers(http_request),
      content_type: "application/json",
      body: bit_array.from_string(http_request.body),
      timeout_ms:,
      from: #(watcher, Unread),
      with: take,
    )
    |> result.map_error(fn(error) { ports.Interrupted(outbound.failure(error)) }),
  )
  case answered {
    ffi.HttpWhole(response) -> read(response)
    ffi.HttpStreamed(#(_, Unread)) -> read(#(200, [], <<>>))
    ffi.HttpStreamed(#(watcher, Whole(body))) -> {
      use reply <- result.map(read(#(200, [], body)))
      case reply.model == watcher.route {
        True -> show(watcher, reply.content)
        False -> watcher
      }
      reply
    }
    ffi.HttpStreamed(#(watcher, Events(stream))) -> {
      use #(reply, rest) <- result.map(
        stream.finish(stream) |> result.map_error(ports.Interrupted),
      )
      show(watcher, rest)
      reply
    }
  }
}

fn take(
  state: #(Watcher, Body),
  headers: List(#(String, String)),
  bytes: BitArray,
) -> #(Watcher, Body) {
  let #(watcher, body) = state
  case body {
    Unread ->
      case is_event_stream(headers) {
        True -> Events(stream.new(watcher.route, reply.byte_limit))
        False -> Whole(<<>>)
      }
      |> fn(body) { take(#(watcher, body), headers, bytes) }
    Events(stream) -> {
      let #(stream, text) = stream.push(stream, bytes, ffi.monotonic_ms())
      #(show(watcher, text), Events(stream))
    }
    // What is over the limit is enough to refuse the reply.
    Whole(read) ->
      case bit_array.byte_size(read) > reply.byte_limit {
        True -> state
        False -> #(watcher, Whole(<<read:bits, bytes:bits>>))
      }
  }
}

fn is_event_stream(headers: List(#(String, String))) -> Bool {
  case list.key_find(headers, "content-type") {
    Ok(value) ->
      string.starts_with(string.lowercase(value), "text/event-stream")
    Error(Nil) -> False
  }
}

fn show(watcher: Watcher, text: String) -> Watcher {
  case watcher.show, text {
    None, _ | _, "" -> watcher
    Some(show), _ ->
      case show(text) {
        Ok(Nil) -> watcher
        Error(ports.NotShown) -> Watcher(..watcher, show: None)
      }
  }
}

/// Neither the body nor a header of a refusal leaves this module and
/// `outbound`.
fn read(response: ffi.HttpReply) -> Result(Reply, ports.Interrupted) {
  let #(status, _, bytes) = response
  use <- bool.guard(
    when: bit_array.byte_size(bytes) > reply.byte_limit,
    return: lost(domain.Lost("reply_too_large")),
  )
  case status {
    200 -> reply.parse(bytes) |> result.map_error(ports.Interrupted)
    400 | 413 | 422 ->
      case reply.context_refusal(bytes) {
        True -> lost(domain.ContextOverflow)
        False -> lost(outbound.refusal(response))
      }
    _ -> lost(outbound.refusal(response))
  }
}

fn lost(failure: domain.Failure) -> Result(a, ports.Interrupted) {
  Error(ports.Interrupted(failure))
}
