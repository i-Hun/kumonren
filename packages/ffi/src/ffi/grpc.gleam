//// The part of the gRPC bridge that speaks the language of `grpcbox`.

import ffi/clock
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode
import gleam/erlang/atom.{type Atom}
import gleam/erlang/charlist.{type Charlist}
import gleam/erlang/process
import gleam/int
import gleam/result
import gleam/uri

pub type Event {
  Data(BitArray)
  Ended(status: Int, message: String)
  Lost
  Other
}

/// `{data, Id, Bytes}`, `{trailers, Id, {Status, Message, Metadata}}`,
/// `{eos, Id}` and `{'DOWN', ...}`, see `grpcbox_client_stream`.
pub fn event(message: Dynamic) -> Event {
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

/// Opens a stream and sends the only message. The answer comes as messages to
/// the calling process.
pub fn start(
  channel: String,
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
      #(atom.to_dynamic(atom.create("channel")), dynamic.string(channel)),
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

pub fn open(
  name: String,
  host: String,
  port: Int,
  authority: String,
  certificate: String,
  key: String,
) -> Result(Dynamic, Dynamic) {
  let file = fn(option, path) {
    #(atom.create(option), charlist_to_dynamic(charlist.from_string(path)))
  }
  let tls = [
    #(atom.create("verify"), atom.to_dynamic(atom.create("verify_peer"))),
    file("cacertfile", authority),
    file("certfile", certificate),
    file("keyfile", key),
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
}

@external(erlang, "grpcbox_channel_sup", "start_child")
fn start_child(
  name: String,
  endpoints: List(#(Atom, Charlist, Int, List(#(Atom, Dynamic)))),
  options: Dynamic,
) -> Result(Dynamic, Dynamic)

@external(erlang, "gleam_stdlib", "identity")
fn charlist_to_dynamic(text: Charlist) -> Dynamic

/// How a call ended other than well.
pub type End {
  Expired
  Failed(status: Int, message: String)
  NoStatus
}

/// Folds over the messages of an answer until its end or the deadline.
pub fn collect(
  selector: process.Selector(Event),
  deadline: Int,
  state: state,
  fold: fn(state, BitArray) -> state,
) -> Result(state, End) {
  case
    process.selector_receive(
      selector,
      int.max(0, deadline - clock.monotonic_ms()),
    )
  {
    Ok(Data(bytes)) -> collect(selector, deadline, fold(state, bytes), fold)
    Ok(Ended(status: 0, ..)) -> Ok(state)
    Ok(Ended(status: 4, ..)) | Error(Nil) -> Error(Expired)
    Ok(Ended(status:, message:)) -> Error(Failed(status:, message:))
    Ok(Lost) -> Error(NoStatus)
    Ok(Other) -> collect(selector, deadline, state, fold)
  }
}
