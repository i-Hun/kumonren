//// Bridges to packages without types. No logic of ours lives here.
////
//// HTTP goes through `httpc`, gRPC through `grpcbox`: messages go in and out as
//// bytes. Jobs go through `Oban`, see `ffi/queue.ex`.

import ffi/grpc
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode
import gleam/erlang/atom.{type Atom}
import gleam/erlang/charlist.{type Charlist}
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/result
import gleam/string

/// A named connection. It connects at the first call and again after a loss.
pub opaque type Channel {
  Channel(name: String)
}

/// PEM files. Both sides prove who they are.
pub type Certificates {
  Certificates(authority: String, certificate: String, key: String)
}

pub type Failure {
  /// The server answered with a status other than OK.
  Refused(status: Int, message: String)
  Timeout
  /// No connection, or it was lost before the server said how the call ended.
  Unreachable(detail: String)
}

pub fn open_grpc(
  name name: String,
  host host: String,
  port port: Int,
  certificates certificates: Certificates,
) -> Result(Channel, String) {
  use _ <- result.try(
    ensure_all_started(atom.create("grpcbox"))
    |> result.map_error(string.inspect),
  )
  let file = fn(option, path) {
    #(atom.create(option), charlist_to_dynamic(charlist.from_string(path)))
  }
  let tls = [
    #(atom.create("verify"), atom.to_dynamic(atom.create("verify_peer"))),
    file("cacertfile", certificates.authority),
    file("certfile", certificates.certificate),
    file("keyfile", certificates.key),
    #(
      atom.create("alpn_advertised_protocols"),
      dynamic.list([dynamic.string("h2")]),
    ),
  ]
  start_child(
    name,
    [#(atom.create("https"), charlist.from_string(host), port, tls)],
    dynamic.properties([]),
  )
  |> result.replace(Channel(name:))
  |> result.map_error(string.inspect)
}

/// Sends one message and folds over the messages of the answer. `Ok` means
/// that the server itself said that the call succeeded.
pub fn call_grpc(
  channel: Channel,
  path path: String,
  message message: BitArray,
  timeout_ms timeout_ms: Int,
  from state: state,
  with fold: fn(state, BitArray) -> state,
) -> Result(state, Failure) {
  // grpcbox writes to the mailbox of the caller, also after a timeout, so
  // each call gets a process of its own.
  let reply = process.new_subject()
  let caller =
    process.spawn_unlinked(fn() {
      let selector = process.new_selector() |> process.select_other(grpc.event)
      let answer = case grpc.start(channel.name, path, message, timeout_ms) {
        Ok(_) -> collect(selector, monotonic_ms() + timeout_ms, state, fold)
        Error(reason) -> Error(Unreachable(string.inspect(reason)))
      }
      process.send(reply, answer)
    })
  let monitor = process.monitor(caller)
  let answer =
    process.new_selector()
    |> process.select(reply)
    |> process.select_specific_monitor(monitor, fn(down) {
      Error(Unreachable(string.inspect(down)))
    })
    |> process.selector_receive(timeout_ms)
  process.demonitor_process(monitor)
  case answer {
    Ok(answer) -> answer
    Error(Nil) -> {
      process.kill(caller)
      Error(Timeout)
    }
  }
}

fn collect(
  selector: process.Selector(grpc.Event),
  deadline: Int,
  state: state,
  fold: fn(state, BitArray) -> state,
) -> Result(state, Failure) {
  case
    process.selector_receive(selector, int.max(0, deadline - monotonic_ms()))
  {
    Ok(grpc.Data(bytes)) ->
      collect(selector, deadline, fold(state, bytes), fold)
    Ok(grpc.Ended(status: 0, ..)) -> Ok(state)
    Ok(grpc.Ended(status: 4, ..)) | Error(Nil) -> Error(Timeout)
    Ok(grpc.Ended(status:, message:)) -> Error(Refused(status:, message:))
    Ok(grpc.Lost) -> Error(Unreachable("the stream ended without a status"))
    Ok(grpc.Other) -> collect(selector, deadline, state, fold)
  }
}

pub type HttpFailure {
  HttpTimeout
  /// The certificate or the handshake was refused.
  HttpTls
  /// No connection.
  HttpUnreachable
  /// The connection broke or the reply was not HTTP.
  HttpBroken
}

/// Milliseconds of a clock that never goes back. It counts from an arbitrary
/// point, so only a difference of two readings means anything.
pub fn monotonic_ms() -> Int {
  monotonic_time(atom.create("millisecond"))
}

/// Status, headers with lower-case names and body.
pub type HttpReply =
  #(Int, List(#(String, String)), BitArray)

/// One POST request with `httpc`, the client of Erlang. `gleam_httpc` wraps it
/// too, but cannot switch off its repeat after a `Retry-After` reply. The
/// request is sent once and no redirect is followed. TLS is
/// verified against the certificates of the system.
pub fn http_post(
  url url: String,
  headers headers: List(#(String, String)),
  content_type content_type: String,
  body body: BitArray,
  timeout_ms timeout_ms: Int,
) -> Result(HttpReply, HttpFailure) {
  let text = charlist.from_string
  #(text(url), http_headers(headers), text(content_type), body)
  |> http_send("post", _, timeout_ms)
}

pub type HttpMethod {
  HttpGet
  HttpPut
}

/// Like `http_post`, without a body.
pub fn http_request(
  method method: HttpMethod,
  url url: String,
  headers headers: List(#(String, String)),
  timeout_ms timeout_ms: Int,
) -> Result(HttpReply, HttpFailure) {
  let text = charlist.from_string
  let headers = http_headers(headers)
  case method {
    HttpGet -> http_send("get", #(text(url), headers), timeout_ms)
    HttpPut ->
      http_send("put", #(text(url), headers, text(""), <<>>), timeout_ms)
  }
}

fn http_headers(headers: List(#(String, String))) {
  use header <- list.map(headers)
  #(charlist.from_string(header.0), charlist.from_string(header.1))
}

fn http_send(
  method: String,
  request: request,
  timeout_ms: Int,
) -> Result(HttpReply, HttpFailure) {
  use _ <- result.try(
    ensure_all_started(atom.create("inets")) |> result.replace_error(HttpBroken),
  )
  use _ <- result.try(
    ensure_all_started(atom.create("ssl")) |> result.replace_error(HttpBroken),
  )
  let http_options = [
    http_option("timeout", dynamic.int(timeout_ms)),
    http_option("autoredirect", dynamic.bool(False)),
    http_option("autoretry", dynamic.int(0)),
  ]
  let options = [
    http_option("body_format", atom.to_dynamic(atom.create("binary"))),
    // IPv6 first, as `gleam_httpc` does.
    http_option(
      "socket_opts",
      dynamic.list([
        dynamic.array([
          atom.to_dynamic(atom.create("ipfamily")),
          atom.to_dynamic(atom.create("inet6fb4")),
        ]),
      ]),
    ),
  ]
  httpc_request(atom.create(method), request, http_options, options)
  |> decode.run(http_reply_decoder())
  |> result.replace_error(HttpBroken)
  |> result.flatten
}

fn http_option(name: String, value: Dynamic) -> #(Atom, Dynamic) {
  #(atom.create(name), value)
}

/// `{ok, {{Version, Status, Reason}, Headers, Body}}` or `{error, Reason}`.
fn http_reply_decoder() -> decode.Decoder(Result(HttpReply, HttpFailure)) {
  use tag <- decode.field(0, atom.decoder())
  case atom.to_string(tag) {
    "ok" -> {
      use status <- decode.subfield([1, 0, 1], decode.int)
      use headers <- decode.subfield([1, 1], decode.dynamic)
      use body <- decode.subfield([1, 2], decode.bit_array)
      // A header that does not decode costs only that header.
      let headers =
        decode.run(headers, http_headers_decoder()) |> result.unwrap([])
      decode.success(Ok(#(status, headers, body)))
    }
    _ -> {
      use reason <- decode.field(1, decode.dynamic)
      decode.success(Error(http_failure(reason)))
    }
  }
}

/// `[{Field, Value}]`, where `httpc` gives both as charlists, as lower-case
/// names.
fn http_headers_decoder() -> decode.Decoder(List(#(String, String))) {
  decode.list(http_header_decoder())
}

fn http_header_decoder() -> decode.Decoder(#(String, String)) {
  decode.at([0], http_text())
  |> decode.then(fn(name) {
    decode.at([1], http_text())
    |> decode.map(fn(value) { #(string.lowercase(name), value) })
  })
}

/// A header of `httpc` is a charlist, a binary or already a string.
fn http_text() -> decode.Decoder(String) {
  decode.dynamic
  |> decode.then(fn(value) {
    case decode.run(value, decode.string) {
      Ok(text) -> decode.success(text)
      Error(_) ->
        case decode.run(value, decode.list(decode.int)) {
          Ok(codes) ->
            case list.try_map(codes, string.utf_codepoint) {
              Ok(codepoints) ->
                decode.success(string.from_utf_codepoints(codepoints))
              Error(_) -> decode.failure("", "header")
            }
          Error(_) -> decode.failure("", "header")
        }
    }
  })
}

/// `timeout`, `{failed_connect, [_, {inet, _, Reason}]}` or anything else.
fn http_failure(reason: Dynamic) -> HttpFailure {
  let tag = decode.one_of(atom.decoder(), [decode.at([0], atom.decoder())])
  case decode.run(reason, tag) |> result.map(atom.to_string) {
    Ok("timeout") -> HttpTimeout
    Ok("failed_connect") -> connect_failure(reason)
    _ -> HttpBroken
  }
}

fn connect_failure(reason: Dynamic) -> HttpFailure {
  let attempts =
    decode.run(reason, decode.at([1], decode.list(decode.dynamic)))
    |> result.unwrap([])
  let alert =
    list.any(attempts, fn(attempt) {
      decode.run(attempt, decode.at([2, 0], atom.decoder()))
      == Ok(atom.create("tls_alert"))
    })
  case alert {
    True -> HttpTls
    False -> HttpUnreachable
  }
}

/// The worker that Oban calls for every job of ours.
pub const queue_worker = "Ffi.Queue.Worker"

pub type QueueDatabase {
  QueueDatabase(
    host: String,
    port: Int,
    name: String,
    user: String,
    password: String,
    tls: QueueTls,
  )
}

pub type QueueTls {
  TlsVerified
  TlsUnverified
  TlsOff
}

/// `pause` gives the seconds to wait after an attempt with this number.
pub type QueuePlan {
  QueuePlan(
    connections: Int,
    rescue_after_ms: Int,
    rescue_every_ms: Int,
    look_every_ms: Int,
    pause: fn(Int) -> Int,
  )
}

pub type Queue {
  Queue(name: String, limit_ms: Int, run: fn(QueueJob) -> QueueAnswer)
}

pub type QueueJob {
  QueueJob(key: String, payload: String, attempt: Int, attempts: Int)
}

pub type QueueAnswer {
  Completed
  Repeat(reason: String)
  Stop(reason: String)
}

/// Starts one instance of Oban on the schema `jobs`, linked to the caller. All
/// nodes give it the same name, and one VM gives each instance its own. Every
/// name becomes an atom, so names never come from users.
pub fn start_queues(
  instance: String,
  database: QueueDatabase,
  plan: QueuePlan,
  queues: List(Queue),
) -> Result(process.Pid, String) {
  start_oban(atom.create(instance), database, plan, queues)
  |> result.map_error(string.inspect)
}

@external(erlang, "Elixir.Ffi.Queue", "start")
fn start_oban(
  instance: Atom,
  database: QueueDatabase,
  plan: QueuePlan,
  queues: List(Queue),
) -> Result(process.Pid, Dynamic)

/// The version of its tables that this Oban needs.
@external(erlang, "Elixir.Oban.Migrations.Postgres", "current_version")
pub fn queue_schema_version() -> Int

/// `{Url, Headers}` for GET, `{Url, Headers, ContentType, Body}` for the others.
@external(erlang, "httpc", "request")
fn httpc_request(
  method: Atom,
  request: request,
  http_options: List(#(Atom, Dynamic)),
  options: List(#(Atom, Dynamic)),
) -> Dynamic

@external(erlang, "erlang", "monotonic_time")
fn monotonic_time(unit: Atom) -> Int

@external(erlang, "application", "ensure_all_started")
fn ensure_all_started(application: Atom) -> Result(Dynamic, Dynamic)

@external(erlang, "grpcbox_channel_sup", "start_child")
fn start_child(
  name: String,
  endpoints: List(#(Atom, Charlist, Int, List(#(Atom, Dynamic)))),
  options: Dynamic,
) -> Result(Dynamic, Dynamic)

@external(erlang, "gleam_stdlib", "identity")
fn charlist_to_dynamic(text: Charlist) -> Dynamic
