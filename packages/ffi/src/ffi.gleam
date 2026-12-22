//// Bridges to packages without types. No logic of ours lives here.
////
//// gRPC goes through `grpcbox`: messages go in and out as bytes.

import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode
import gleam/erlang/atom.{type Atom}
import gleam/erlang/charlist.{type Charlist}
import gleam/erlang/process
import gleam/int
import gleam/result
import gleam/string
import gleam/uri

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
      let selector = process.new_selector() |> process.select_other(event)
      let answer = case start(channel, path, message, timeout_ms) {
        Ok(_) -> collect(selector, now() + timeout_ms, state, fold)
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

type Event {
  Data(BitArray)
  Ended(status: Int, message: String)
  Lost
  Other
}

fn collect(
  selector: process.Selector(Event),
  deadline: Int,
  state: state,
  fold: fn(state, BitArray) -> state,
) -> Result(state, Failure) {
  case process.selector_receive(selector, int.max(0, deadline - now())) {
    Ok(Data(bytes)) -> collect(selector, deadline, fold(state, bytes), fold)
    Ok(Ended(status: 0, ..)) -> Ok(state)
    Ok(Ended(status: 4, ..)) | Error(Nil) -> Error(Timeout)
    Ok(Ended(status:, message:)) -> Error(Refused(status:, message:))
    Ok(Lost) -> Error(Unreachable("the stream ended without a status"))
    Ok(Other) -> collect(selector, deadline, state, fold)
  }
}

/// `{data, Id, Bytes}`, `{trailers, Id, {Status, Message, Metadata}}`,
/// `{eos, Id}` and `{'DOWN', ...}`, see `grpcbox_client_stream`.
fn event(message: Dynamic) -> Event {
  let decoder = {
    use tag <- decode.field(0, atom.decoder())
    case atom.to_string(tag) {
      "data" -> decode.at([2], decode.bit_array) |> decode.map(Data)
      "trailers" -> {
        use status <- decode.subfield([2, 0], decode.string)
        use message <- decode.subfield(
          [2, 1],
          decode.one_of(decode.string, [decode.success("")]),
        )
        decode.success(Ended(
          status: int.parse(status) |> result.unwrap(2),
          message: uri.percent_decode(message) |> result.unwrap(message),
        ))
      }
      "eos" | "DOWN" -> decode.success(Lost)
      _ -> decode.success(Other)
    }
  }
  decode.run(message, decoder) |> result.unwrap(Other)
}

fn start(
  channel: Channel,
  path: String,
  message: BitArray,
  timeout_ms: Int,
) -> Result(Dynamic, Dynamic) {
  stream(
    with_deadline_after(timeout_ms, atom.create("millisecond")),
    path,
    message,
    GrpcboxDef(atom.create("bytes"), "", fn(bytes) { bytes }, fn(bytes) {
      bytes
    }),
    dynamic.properties([
      #(atom.to_dynamic(atom.create("channel")), dynamic.string(channel.name)),
    ]),
  )
}

/// The record `#grpcbox_def{}`: how to turn messages into bytes and back.
type GrpcboxDef {
  GrpcboxDef(
    service: Atom,
    message_type: String,
    marshal: fn(BitArray) -> BitArray,
    unmarshal: fn(BitArray) -> BitArray,
  )
}

fn now() -> Int {
  monotonic_time(atom.create("millisecond"))
}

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

@external(erlang, "ctx", "with_deadline_after")
fn with_deadline_after(time: Int, unit: Atom) -> Dynamic

@external(erlang, "grpcbox_client", "stream")
fn stream(
  context: Dynamic,
  path: String,
  message: BitArray,
  definition: GrpcboxDef,
  options: Dynamic,
) -> Result(Dynamic, Dynamic)
