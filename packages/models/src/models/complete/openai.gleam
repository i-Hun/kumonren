//// Adapter of the provider port: one request to an OpenAI-compatible endpoint
//// (ADR-0042). It never retries: the bridge sends once, follows no redirect
//// and verifies TLS.

import ffi
import gleam/bit_array
import gleam/bool
import gleam/erlang/process
import gleam/http
import gleam/http/request.{type Request}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri
import models/complete/body
import models/complete/reply.{type Reply}
import models/complete/stream
import models/domain
import models/input
import models/ports

/// The longest sleep the BEAM accepts is `2^32 - 1` ms, so a larger number of
/// seconds cannot be waited for and its `Retry-After` is unreadable.
const max_retry_after_seconds = 4_294_967

/// Time on top of the timeout of the client before the call is given up.
pub const grace_ms = 1000

/// A checked address, its key and a time limit. Only `endpoint` can build one.
pub opaque type Endpoint {
  Endpoint(request: Request(String), timeout_ms: Int)
}

/// The value that cannot be used.
pub type InvalidEndpoint {
  InvalidUrl
  InvalidKey
  InvalidTimeout
}

/// The name of the argument of `endpoint`.
pub fn field(invalid: InvalidEndpoint) -> String {
  case invalid {
    InvalidUrl -> "url"
    InvalidKey -> "key"
    InvalidTimeout -> "timeout_ms"
  }
}

/// `url` goes up to the version, such as `https://host/v1`. Nothing is sent, so
/// a wrong key shows only later.
pub fn endpoint(
  url url: String,
  key key: String,
  timeout_ms timeout_ms: Int,
) -> Result(Endpoint, InvalidEndpoint) {
  use base <- result.try(request.to(url) |> result.replace_error(InvalidUrl))
  use <- bool.guard(
    // The client gets a URL, where an IPv6 address would need brackets.
    when: base.host == ""
      || string.contains(base.host, ":")
      || base.query != None
      || option.unwrap(base.port, 1) > 65_535,
    return: Error(InvalidUrl),
  )
  use <- bool.guard(when: !is_key(key), return: Error(InvalidKey))
  use <- bool.guard(when: timeout_ms < 1, return: Error(InvalidTimeout))
  let path = trim_slashes(base.path) <> "/chat/completions"
  let request =
    base
    |> request.set_method(http.Post)
    |> request.set_path(path)
    |> request.set_header("authorization", "Bearer " <> key)
    |> request.set_header("content-type", "application/json")
    // A reused connection lets the client send a request a second time.
    |> request.set_header("connection", "close")
  Ok(Endpoint(request:, timeout_ms:))
}

/// Printable ASCII without spaces: anything else could add a header.
fn is_key(key: String) -> Bool {
  key != ""
  && list.all(string.to_utf_codepoints(key), fn(codepoint) {
    let code = string.utf_codepoint_to_int(codepoint)
    code > 32 && code < 127
  })
}

fn trim_slashes(path: String) -> String {
  case string.ends_with(path, "/") {
    True -> trim_slashes(string.drop_end(path, 1))
    False -> path
  }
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
  use body <- result.try(
    body.encode(wanted, asked)
    |> result.replace_error(ports.Interrupted(domain.Unusable("unknown_image"))),
  )
  let http_request = request.set_body(endpoint.request, body)
  case wanted.show {
    None -> {
      use response <- result.try(dispatch(http_request, endpoint.timeout_ms))
      use reply <- result.map(read(response))
      reply.answer(reply, asked.tools)
    }
    Some(show) -> {
      let watcher = Watcher(route: wanted.route, show: Some(show))
      use reply <- result.map(watch(http_request, endpoint.timeout_ms, watcher))
      reply.answer(reply, asked.tools)
    }
  }
}

/// A process of its own: a late message of the client does not reach the
/// caller, and the call ends in time whatever the client does.
fn dispatch(
  http_request: Request(String),
  timeout_ms: Int,
) -> Result(#(Int, List(#(String, String)), BitArray), ports.Interrupted) {
  let inbox = process.new_subject()
  let caller =
    process.spawn_unlinked(fn() {
      let sent =
        ffi.http_post(
          url: request.to_uri(http_request) |> uri.to_string,
          headers: headers(http_request),
          content_type: "application/json",
          body: bit_array.from_string(http_request.body),
          timeout_ms:,
        )
      process.send(inbox, Some(sent))
    })
  let monitor = process.monitor(caller)
  let selector =
    process.new_selector()
    |> process.select(inbox)
    |> process.select_specific_monitor(monitor, fn(_) { None })
  let received =
    process.selector_receive(from: selector, within: timeout_ms + grace_ms)
  process.demonitor_process(monitor)
  case received {
    Ok(Some(Ok(response))) -> Ok(response)
    Ok(Some(Error(error))) -> Error(ports.Interrupted(failure(error)))
    Ok(None) -> Error(ports.Interrupted(domain.Lost("connection")))
    Error(Nil) -> {
      process.kill(caller)
      Error(ports.Interrupted(domain.Lost("timeout")))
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
      url: request.to_uri(http_request) |> uri.to_string,
      headers: headers(http_request),
      content_type: "application/json",
      body: bit_array.from_string(http_request.body),
      timeout_ms:,
      from: #(watcher, Unread),
      with: take,
    )
    |> result.map_error(fn(error) { ports.Interrupted(failure(error)) }),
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

/// `tls` did not let the request leave and a repeat cannot fix a certificate;
/// no connection at all may be repeated.
fn failure(error: ffi.HttpFailure) -> domain.Failure {
  case error {
    ffi.HttpTimeout -> domain.Lost("timeout")
    ffi.HttpTls -> domain.Unusable("tls")
    ffi.HttpUnreachable -> domain.NotConnected
    ffi.HttpBroken -> domain.Lost("connection")
  }
}

/// A whole number of seconds of `Retry-After` that fits the timer of the BEAM.
/// Anything else the provider put there, a date or a huge value included, is
/// unreadable and stops the series.
fn retry_after(headers: List(#(String, String))) -> domain.Wait {
  case list.find(headers, fn(header) { header.0 == "retry-after" }) {
    Error(Nil) -> domain.NotAsked
    Ok(#(_, value)) ->
      case int.parse(string.trim(value)) {
        Ok(seconds) if seconds >= 0 && seconds <= max_retry_after_seconds ->
          domain.AskedMs(seconds * 1000)
        _ -> domain.Unreadable
      }
  }
}

/// Neither the body nor a header of a refusal leaves this module: a header is
/// read only as `Retry-After`.
fn read(response: ffi.HttpReply) -> Result(Reply, ports.Interrupted) {
  let #(status, headers, bytes) = response
  use <- bool.lazy_guard(status != 200, fn() {
    lost(domain.Refused(status:, wait: retry_after(headers)))
  })
  use <- bool.guard(
    when: bit_array.byte_size(bytes) > reply.byte_limit,
    return: lost(domain.Lost("reply_too_large")),
  )
  reply.parse(bytes)
  |> result.replace_error(ports.Interrupted(domain.Lost("invalid_reply")))
}

fn lost(failure: domain.Failure) -> Result(a, ports.Interrupted) {
  Error(ports.Interrupted(failure))
}
