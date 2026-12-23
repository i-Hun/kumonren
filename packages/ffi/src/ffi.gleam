//// Bridges to packages without types. No logic of ours lives here.
////
//// HTTP goes through `httpc`, gRPC through `grpcbox`: messages go in and out as
//// bytes. Jobs go through `Oban`, see `ffi/queue.ex`.

import ffi/address
import ffi/grpc
import ffi/http_messages
import gleam/dynamic.{type Dynamic}
import gleam/erlang/atom.{type Atom}
import gleam/erlang/charlist
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/result
import gleam/string

/// Convert only lost sockets that pog 4.1 cannot represent as a QueryError.
@external(erlang, "Elixir.Ffi.Pog", "connected")
pub fn connected(work: fn(c) -> r, run: fn(fn(c) -> r) -> a) -> Result(a, Nil)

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
  grpc.open(
    name,
    host,
    port,
    certificates.authority,
    certificates.certificate,
    certificates.key,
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
  use _ <- result.try(start_http_client())
  httpc_request(
    atom.create(method),
    request,
    http_messages.request_options(timeout_ms),
    http_messages.client_options([]),
  )
  |> http_messages.reply
  |> result.map_error(http_failure)
}

/// What came back: a whole reply, or a reply with status 200 whose body went
/// through the fold as it arrived.
pub type HttpAnswer(state) {
  HttpWhole(HttpReply)
  HttpStreamed(state)
}

/// Time on top of the timeout for a fold that still works on the last bytes.
const fold_grace_ms = 1000

/// Like `http_post`, but the body of a reply with status 200 is folded while it
/// arrives: `fold` gets the headers and the next bytes, cut anywhere. Bytes that
/// came together with the headers may wait for the next ones. The end of a body
/// without a length looks the same whether the server finished or broke off, so
/// the caller must know from the bytes that they are complete. `fold` runs in a
/// process of its own and is killed with it soon after the timeout.
pub fn http_post_stream(
  url url: String,
  headers headers: List(#(String, String)),
  content_type content_type: String,
  body body: BitArray,
  timeout_ms timeout_ms: Int,
  from state: state,
  with fold: fn(state, List(#(String, String)), BitArray) -> state,
) -> Result(HttpAnswer(state), HttpFailure) {
  use _ <- result.try(start_http_client())
  let text = charlist.from_string
  let answers = process.new_subject()
  // The client writes to the mailbox of the reader, never to the one of the
  // caller, also when it is late.
  let reader =
    process.spawn_unlinked(fn() {
      let selector =
        process.new_selector() |> process.select_other(http_messages.event)
      let deadline = monotonic_ms() + timeout_ms
      process.send(answers, read_stream(selector, deadline, [], state, fold))
    })
  let monitor = process.monitor(reader)
  let sent =
    httpc_request(
      atom.create("post"),
      #(text(url), http_headers(headers), text(content_type), body),
      http_messages.request_options(timeout_ms),
      http_messages.client_options([
        #("sync", dynamic.bool(False)),
        #("stream", atom.to_dynamic(atom.create("self"))),
        #("receiver", http_messages.pid_to_dynamic(reader)),
      ]),
    )
    |> http_messages.request_id
    |> result.map_error(http_failure)
  let answer = {
    use request_id <- result.try(sent)
    let answer =
      process.new_selector()
      |> process.select(answers)
      |> process.select_specific_monitor(monitor, fn(_) { Error(HttpBroken) })
      |> process.selector_receive(timeout_ms + fold_grace_ms)
      |> result.unwrap(Error(HttpTimeout))
    case answer {
      Ok(_) -> Nil
      Error(_) -> httpc_cancel(request_id)
    }
    answer
  }
  process.demonitor_process(monitor)
  process.kill(reader)
  answer
}

fn read_stream(
  selector: process.Selector(http_messages.Event),
  deadline: Int,
  headers: List(#(String, String)),
  state: state,
  fold: fn(state, List(#(String, String)), BitArray) -> state,
) -> Result(HttpAnswer(state), HttpFailure) {
  let left = int.max(0, deadline - monotonic_ms())
  case process.selector_receive(selector, left) {
    Error(Nil) -> Error(HttpTimeout)
    Ok(http_messages.Whole(reply)) -> Ok(HttpWhole(reply))
    Ok(http_messages.Started(headers)) ->
      read_stream(selector, deadline, headers, state, fold)
    Ok(http_messages.Part(bytes)) ->
      fold(state, headers, bytes)
      |> read_stream(selector, deadline, headers, _, fold)
    Ok(http_messages.Finished) -> Ok(HttpStreamed(state))
    Ok(http_messages.Failed(failure)) -> Error(http_failure(failure))
    Ok(http_messages.Unknown) ->
      read_stream(selector, deadline, headers, state, fold)
  }
}

fn start_http_client() -> Result(Nil, HttpFailure) {
  ["inets", "ssl"]
  |> list.try_each(fn(name) { ensure_all_started(atom.create(name)) })
  |> result.replace_error(HttpBroken)
}

fn http_failure(failure: http_messages.Failure) -> HttpFailure {
  case failure {
    http_messages.TimedOut -> HttpTimeout
    http_messages.TlsRefused -> HttpTls
    http_messages.NotConnected -> HttpUnreachable
    http_messages.Broken -> HttpBroken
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
  Queue(
    name: String,
    remaining_ms: fn(Int) -> Int,
    run: fn(QueueJob) -> QueueAnswer,
  )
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

@external(erlang, "httpc", "cancel_request")
fn httpc_cancel(request_id: Dynamic) -> Nil

/// The first IPv4 address of a host, as this computer resolves its name.
pub const ipv4 = address.ipv4

@external(erlang, "erlang", "monotonic_time")
fn monotonic_time(unit: Atom) -> Int

@external(erlang, "application", "ensure_all_started")
fn ensure_all_started(application: Atom) -> Result(Dynamic, Dynamic)
