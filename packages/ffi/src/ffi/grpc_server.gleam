//// The part of the gRPC bridge that answers: unary calls over `cowboy`, one
//// message in, one message out, the status in the trailers.

import ffi/application
import gleam/bit_array
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode
import gleam/erlang/atom.{type Atom}
import gleam/erlang/charlist.{type Charlist}
import gleam/erlang/process.{type Pid}
import gleam/int
import gleam/list
import gleam/result
import gleam/string

/// Bytes of one message.
const message_limit = 16_000_000

/// How long a message may take to arrive.
const message_ms = 10_000

/// Longer than clients keep an idle connection, so that they close it first.
const idle_ms = 600_000

/// Why the server does not listen.
pub type StartFailure {
  ServerNotStarted(application.Failure)
  /// `bind` is not an address of a computer.
  InvalidAddress(bind: String, reason: Dynamic)
  /// `ranch` described the listener in a form that we do not know.
  UnknownListener(List(decode.DecodeError))
  NotListening(reason: Dynamic)
}

/// The reason alone, without the address.
pub fn start_failure_to_string(failure: StartFailure) -> String {
  case failure {
    ServerNotStarted(failure) -> application.failure_to_string(failure)
    InvalidAddress(bind: _, reason:) | NotListening(reason:) ->
      string.inspect(reason)
    UnknownListener(errors) -> string.inspect(errors)
  }
}

/// Gets the path of a call and its message. Gives the message to answer, or a
/// gRPC status other than 0.
pub type Answer =
  fn(String, BitArray) -> Result(BitArray, Int)

/// Listens on an address of this computer, linked to the caller. The three
/// texts before `answer` are PEM files: the authority that signs certificates
/// of clients, our certificate and its key. A client without a certificate of
/// that authority gets no connection. Each call runs `answer` in a process of
/// its own; when that crashes, the client gets no answer.
pub fn start(
  name: String,
  bind: String,
  port: Int,
  authority: String,
  certificate: String,
  key: String,
  answer: Answer,
) -> Result(Pid, StartFailure) {
  use _ <- result.try(
    application.start(["cowboy"]) |> result.map_error(ServerNotStarted),
  )
  use ip <- result.try(
    parse_address(charlist.from_string(bind))
    |> result.map_error(InvalidAddress(bind:, reason: _)),
  )
  let file = fn(path) { charlist_to_dynamic(charlist.from_string(path)) }
  let socket = [
    #("ip", ip),
    #("port", dynamic.int(port)),
    #("versions", dynamic.list([constant("tlsv1.3")])),
    #("verify", constant("verify_peer")),
    #("fail_if_no_peer_cert", dynamic.bool(True)),
    #("cacertfile", file(authority)),
    #("certfile", file(certificate)),
    #("keyfile", file(key)),
    #("alpn_preferred_protocols", dynamic.list([dynamic.string("h2")])),
  ]
  let transport = [
    #("connection_type", constant("supervisor")),
    #("socket_opts", options_to_dynamic(list.map(socket, option))),
  ]
  let protocol = [
    #("connection_type", constant("supervisor")),
    #("alpn_default_protocol", constant("http2")),
    #("idle_timeout", dynamic.int(idle_ms)),
    #("env", map([#("dispatch", dispatch(answer))])),
  ]
  let child =
    child_spec(
      name,
      atom.create("ranch_ssl"),
      map(transport),
      atom.create("cowboy_tls"),
      map(protocol),
    )
  let start = {
    use module <- decode.field(0, atom.decoder())
    use function <- decode.field(1, atom.decoder())
    use arguments <- decode.field(2, decode.list(decode.dynamic))
    decode.success(#(module, function, arguments))
  }
  use #(module, function, arguments) <- result.try(
    decode.run(child, decode.at([atom.create("start")], start))
    |> result.map_error(UnknownListener),
  )
  apply(module, function, arguments) |> result.map_error(NotListening)
}

/// Every path goes to `init` of this module, which finds `answer` as its state.
fn dispatch(answer: Answer) -> Dynamic {
  let any = atom.create("_")
  compile([#(any, [#(any, atom.create("ffi@grpc_server"), answer)])])
}

/// Cowboy calls this for each request.
pub fn init(request: Request, answer: Answer) -> #(Atom, Request, Answer) {
  let limits =
    map([
      #("length", dynamic.int(message_limit)),
      #("period", dynamic.int(message_ms)),
    ])
  let #(read, frame, request) = read_body(request, limits)
  let answered = case atom.to_string(read), frame {
    "ok", <<0, size:32, message:bytes-size(size)>> ->
      answer(path(request), message)
    // Compressed: we never said that we can read it.
    "ok", <<1, _:bits>> -> Error(12)
    "ok", _ -> Error(13)
    // More bytes than the limit, or too slow.
    _, _ -> Error(8)
  }
  let #(status, body) = case answered {
    Ok(message) -> #(0, <<0, { bit_array.byte_size(message) }:32, message:bits>>)
    Error(status) -> #(status, <<>>)
  }
  let request =
    stream_reply(200, headers([#("content-type", "application/grpc")]), request)
  stream_body(body, atom.create("nofin"), request)
  stream_trailers(headers([#("grpc-status", int.to_string(status))]), request)
  #(atom.create("ok"), request, answer)
}

/// The request of `cowboy_req`, which only its functions read.
pub type Request

fn constant(name: String) -> Dynamic {
  atom.to_dynamic(atom.create(name))
}

fn option(option: #(String, Dynamic)) -> #(Atom, Dynamic) {
  #(atom.create(option.0), option.1)
}

fn map(options: List(#(String, Dynamic))) -> Dynamic {
  list.map(options, fn(option) { #(constant(option.0), option.1) })
  |> dynamic.properties
}

fn headers(pairs: List(#(String, String))) -> Dynamic {
  list.map(pairs, fn(pair) { #(dynamic.string(pair.0), dynamic.string(pair.1)) })
  |> dynamic.properties
}

@external(erlang, "ranch", "child_spec")
fn child_spec(
  name: String,
  transport: Atom,
  transport_options: Dynamic,
  protocol: Atom,
  protocol_options: Dynamic,
) -> Dynamic

@external(erlang, "erlang", "apply")
fn apply(
  module: Atom,
  function: Atom,
  arguments: List(Dynamic),
) -> Result(Pid, Dynamic)

@external(erlang, "cowboy_router", "compile")
fn compile(hosts: List(#(Atom, List(#(Atom, Atom, Answer))))) -> Dynamic

@external(erlang, "cowboy_req", "path")
fn path(request: Request) -> String

@external(erlang, "cowboy_req", "read_body")
fn read_body(request: Request, options: Dynamic) -> #(Atom, BitArray, Request)

@external(erlang, "cowboy_req", "stream_reply")
fn stream_reply(status: Int, headers: Dynamic, request: Request) -> Request

@external(erlang, "cowboy_req", "stream_body")
fn stream_body(bytes: BitArray, more: Atom, request: Request) -> Nil

@external(erlang, "cowboy_req", "stream_trailers")
fn stream_trailers(trailers: Dynamic, request: Request) -> Nil

@external(erlang, "inet", "parse_address")
fn parse_address(address: Charlist) -> Result(Dynamic, Dynamic)

@external(erlang, "gleam_stdlib", "identity")
fn charlist_to_dynamic(text: Charlist) -> Dynamic

@external(erlang, "gleam_stdlib", "identity")
fn options_to_dynamic(options: List(#(Atom, Dynamic))) -> Dynamic
