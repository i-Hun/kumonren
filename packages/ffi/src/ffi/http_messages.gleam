//// The options that `httpc` gets, and what it returns and sends as typed
//// values. The public names are in `ffi`, which this file cannot import.

import ffi/application
import ffi/clock
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode.{type Decoder}
import gleam/erlang/atom.{type Atom}
import gleam/erlang/charlist.{type Charlist}
import gleam/erlang/process.{type Pid, type Selector}
import gleam/int
import gleam/list
import gleam/result
import gleam/string

/// Why there is no whole reply. Only after `TlsRefused` and `NotConnected` it is
/// sure that the server got no request.
pub type Failure {
  TimedOut
  TlsRefused
  NotConnected
  Broken
}

type Headers =
  List(#(String, String))

/// Status, headers with lower-case names and body.
pub type Reply =
  #(Int, Headers, BitArray)

/// A message about one asynchronous request.
pub type Event {
  /// A reply with a status that is not streamed.
  Whole(Reply)
  Started(Headers)
  Part(BitArray)
  Finished
  Failed(Failure)
  Unknown
}

/// The end of an asynchronous request whose body may be streamed.
pub type Answer(state) {
  Unfolded(Reply)
  Folded(state)
}

/// Time on top of the timeout for a fold that still works on the last bytes.
pub const fold_grace_ms = 1000

/// Starts what `httpc` needs. Safe to call before every request.
pub fn start() -> Result(Nil, application.Failure) {
  application.start(["inets", "ssl"])
}

/// Header names and values as `httpc` takes them.
pub fn request_headers(headers: Headers) -> List(#(Charlist, Charlist)) {
  use header <- list.map(headers)
  #(charlist.from_string(header.0), charlist.from_string(header.1))
}

/// One attempt: no redirect is followed and nothing is sent again. A connect
/// gives up first, so that it is told apart from a request without a reply.
pub fn request_options(timeout_ms: Int) -> List(#(Atom, Dynamic)) {
  named([
    #("timeout", dynamic.int(timeout_ms)),
    // A third: IPv6 and IPv4 are tried one after the other.
    #("connect_timeout", dynamic.int(int.clamp(timeout_ms / 3, 1, 10_000))),
    #("autoredirect", dynamic.bool(False)),
    #("autoretry", dynamic.int(0)),
  ])
}

/// Bodies as binaries and IPv6 before IPv4, with `more` on top.
pub fn client_options(
  more: List(#(String, Dynamic)),
) -> List(#(Atom, Dynamic)) {
  let atom = fn(name) { atom.to_dynamic(atom.create(name)) }
  // IPv6 first, as `gleam_httpc` does.
  let family =
    dynamic.list([dynamic.array([atom("ipfamily"), atom("inet6fb4")])])
  local_options([#("socket_opts", family), ..more])
}

/// Bodies as binaries, for a profile that says itself how to connect.
fn local_options(more: List(#(String, Dynamic))) -> List(#(Atom, Dynamic)) {
  named([#("body_format", atom.to_dynamic(atom.create("binary"))), ..more])
}

fn named(options: List(#(String, Dynamic))) -> List(#(Atom, Dynamic)) {
  list.map(options, fn(option) { #(atom.create(option.0), option.1) })
}

/// `{ok, {{Version, Status, Reason}, Headers, Body}}` or `{error, Reason}`.
pub fn reply(returned: Dynamic) -> Result(Reply, Failure) {
  use whole <- result.try(ok(returned))
  decode.run(whole, reply_decoder()) |> result.replace_error(Broken)
}

/// `{ok, RequestId}` or `{error, Reason}`.
pub fn request_id(returned: Dynamic) -> Result(Dynamic, Failure) {
  ok(returned)
}

fn ok(returned: Dynamic) -> Result(Dynamic, Failure) {
  let decoder = {
    use tag <- decode.field(0, atom.decoder())
    use value <- decode.field(1, decode.dynamic)
    decode.success(case atom.to_string(tag) {
      "ok" -> Ok(value)
      _ -> Error(failure(value))
    })
  }
  decode.run(returned, decoder) |> result.unwrap(Error(Broken))
}

/// `{http, {Id, stream_start, Headers}}`, `{http, {Id, stream, Bytes}}`,
/// `{http, {Id, stream_end, Headers}}`, `{http, {Id, {error, Reason}}}` or, for
/// a status that is not streamed, `{http, {Id, {StatusLine, Headers, Body}}}`.
pub fn event(message: Dynamic) -> Event {
  let streamed = {
    use tag <- decode.subfield([1, 1], atom.decoder())
    use value <- decode.subfield([1, 2], decode.dynamic)
    case atom.to_string(tag) {
      "stream_start" -> decode.success(Started(headers(value)))
      "stream" ->
        case decode.run(value, decode.bit_array) {
          Ok(bytes) -> decode.success(Part(bytes))
          Error(_) -> decode.success(Failed(Broken))
        }
      "stream_end" -> decode.success(Finished)
      _ -> decode.success(Unknown)
    }
  }
  let failed = {
    use tag <- decode.subfield([1, 1, 0], atom.decoder())
    use reason <- decode.subfield([1, 1, 1], decode.dynamic)
    decode.success(case atom.to_string(tag) {
      "error" -> Failed(failure(reason))
      _ -> Unknown
    })
  }
  let whole = decode.at([1, 1], reply_decoder()) |> decode.map(Whole)
  decode.run(message, decode.one_of(streamed, [failed, whole]))
  |> result.unwrap(Unknown)
}

/// Reads the messages of one request until its end, with `fold` over the bytes.
fn read_stream(
  selector: Selector(Event),
  deadline: Int,
  headers: Headers,
  state: state,
  fold: fn(state, Headers, BitArray) -> state,
) -> Result(Answer(state), Failure) {
  let left = int.max(0, deadline - clock.monotonic_ms())
  case process.selector_receive(selector, left) {
    Error(Nil) -> Error(TimedOut)
    Ok(Whole(reply)) -> Ok(Unfolded(reply))
    Ok(Started(headers)) ->
      read_stream(selector, deadline, headers, state, fold)
    Ok(Part(bytes)) ->
      fold(state, headers, bytes)
      |> read_stream(selector, deadline, headers, _, fold)
    Ok(Finished) -> Ok(Folded(state))
    Ok(Failed(failure)) -> Error(failure)
    Ok(Unknown) -> read_stream(selector, deadline, headers, state, fold)
  }
}

fn reply_decoder() -> Decoder(Reply) {
  use status <- decode.subfield([0, 1], decode.int)
  use found <- decode.field(1, decode.dynamic)
  use body <- decode.field(2, decode.bit_array)
  decode.success(#(status, headers(found), body))
}

/// `[{Field, Value}]`, where `httpc` gives both as charlists, as lower-case
/// names. Headers that do not decode are left out.
fn headers(found: Dynamic) -> Headers {
  decode.run(found, decode.list(header_decoder())) |> result.unwrap([])
}

fn header_decoder() -> Decoder(#(String, String)) {
  use name <- decode.field(0, text())
  use value <- decode.field(1, text())
  decode.success(#(string.lowercase(name), value))
}

/// A header of `httpc` is a charlist, a binary or already a string.
fn text() -> Decoder(String) {
  let characters = {
    use codes <- decode.then(decode.list(decode.int))
    case list.try_map(codes, string.utf_codepoint) {
      Ok(codepoints) -> decode.success(string.from_utf_codepoints(codepoints))
      Error(_) -> decode.failure("", "header")
    }
  }
  decode.one_of(decode.string, [characters])
}

/// `timeout`, `{failed_connect, [_, {inet, _, Reason}]}` or anything else.
fn failure(reason: Dynamic) -> Failure {
  let tag = decode.one_of(atom.decoder(), [decode.at([0], atom.decoder())])
  case decode.run(reason, tag) |> result.map(atom.to_string) {
    Ok("timeout") -> TimedOut
    Ok("failed_connect") -> connect_failure(reason)
    _ -> Broken
  }
}

fn connect_failure(reason: Dynamic) -> Failure {
  let attempts =
    decode.run(reason, decode.at([1], decode.list(decode.dynamic)))
    |> result.unwrap([])
  let alert =
    list.any(attempts, fn(attempt) {
      decode.run(attempt, decode.at([2, 0], atom.decoder()))
      == Ok(atom.create("tls_alert"))
    })
  case alert {
    True -> TlsRefused
    False -> NotConnected
  }
}

/// One asynchronous request, folding the bytes of a streamed reply.
pub fn stream(
  method: Atom,
  request: request,
  timeout_ms: Int,
  state: state,
  fold: fn(state, Headers, BitArray) -> state,
) -> Result(Answer(state), Failure) {
  let profile = atom.create("default")
  stream_in(profile, client_options, method, request, timeout_ms, state, fold)
}

/// `stream` through a profile that leads to a socket of this computer.
pub fn stream_locally(
  profile: Atom,
  method: Atom,
  request: request,
  timeout_ms: Int,
  state: state,
  fold: fn(state, Headers, BitArray) -> state,
) -> Result(Answer(state), Failure) {
  stream_in(profile, local_options, method, request, timeout_ms, state, fold)
}

fn stream_in(
  profile: Atom,
  options: fn(List(#(String, Dynamic))) -> List(#(Atom, Dynamic)),
  method: Atom,
  request: request,
  timeout_ms: Int,
  state: state,
  fold: fn(state, Headers, BitArray) -> state,
) -> Result(Answer(state), Failure) {
  let answers = process.new_subject()
  // The client writes to the mailbox of the reader, never to the one of the
  // caller, also when it is late.
  let reader =
    process.spawn_unlinked(fn() {
      let selector = process.new_selector() |> process.select_other(event)
      let deadline = clock.monotonic_ms() + timeout_ms
      read_stream(selector, deadline, [], state, fold)
      |> process.send(answers, _)
    })
  let monitor = process.monitor(reader)
  let sent =
    profile_request(
      method,
      request,
      request_options(timeout_ms),
      options([
        #("sync", dynamic.bool(False)),
        #("stream", atom.to_dynamic(atom.create("self"))),
        #("receiver", pid_to_dynamic(reader)),
      ]),
      profile,
    )
    |> request_id
  let answer = {
    use id <- result.try(sent)
    let answer =
      process.new_selector()
      |> process.select(answers)
      |> process.select_specific_monitor(monitor, fn(_) { Error(Broken) })
      |> process.selector_receive(timeout_ms + fold_grace_ms)
      |> result.unwrap(Error(TimedOut))
    case answer {
      Ok(_) -> Nil
      Error(_) -> cancel_in(id, profile)
    }
    answer
  }
  process.demonitor_process(monitor)
  process.kill(reader)
  answer
}

/// A process as an option of `httpc`.
@external(erlang, "gleam_stdlib", "identity")
pub fn pid_to_dynamic(pid: Pid) -> Dynamic

/// Stops an asynchronous request. Messages that it sent before may still
/// arrive.
@external(erlang, "httpc", "cancel_request")
pub fn cancel(request_id: Dynamic) -> Nil

@external(erlang, "httpc", "cancel_request")
fn cancel_in(request_id: Dynamic, profile: Atom) -> Nil

/// Inets supervises one named profile across calls and caller restarts.
pub fn wait(request: request, timeout_ms: Int) -> Result(Reply, Failure) {
  use profile <- result.try(profile("long_poll"))
  profile_request(
    atom.create("post"),
    request,
    request_options(timeout_ms),
    client_options([]),
    profile,
  )
  |> reply
}

/// Starts the profile of this name, unless it is there.
pub fn profile(name: String) -> Result(Atom, Failure) {
  let profile = atom.create(name)
  let started =
    start_service(atom.create("httpc"), [#(atom.create("profile"), profile)])
  case started {
    Ok(_) -> Ok(profile)
    Error(reason) ->
      case
        decode.run(reason, decode.at([0], atom.decoder()))
        == Ok(atom.create("already_started"))
      {
        True -> Ok(profile)
        False -> Error(Broken)
      }
  }
}

@external(erlang, "inets", "start")
fn start_service(
  service: Atom,
  options: List(#(Atom, Atom)),
) -> Result(Pid, Dynamic)

@external(erlang, "httpc", "request")
fn profile_request(
  method: Atom,
  request: request,
  http_options: List(#(Atom, Dynamic)),
  options: List(#(Atom, Dynamic)),
  profile: Atom,
) -> Dynamic

/// The request of the Erlang client; its reply is read by `reply`.
@external(erlang, "httpc", "request")
pub fn httpc_request(
  method: Atom,
  request: request,
  http_options: List(#(Atom, Dynamic)),
  options: List(#(Atom, Dynamic)),
) -> Dynamic
