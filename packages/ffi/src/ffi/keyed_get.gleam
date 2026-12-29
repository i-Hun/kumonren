//// `httpc` streams 200 and 206 alike and buffers other bodies. Instead use
//// OTP's HTTP packet decoder over TLS. Unless the caller wants the body, close
//// as soon as we have a status.

import exception
import ffi/application
import ffi/clock
import ffi/download
import gleam/bit_array
import gleam/bool
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode
import gleam/erlang/atom
import gleam/erlang/charlist.{type Charlist}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri

pub type Failure {
  NoAnswer
}

/// What to send and whether to read the answer. The caller checks `method` and
/// `body`; neither may come from a sandbox unchecked.
pub type Call {
  Call(method: String, body: Option(String), read_body: Bool)
}

/// The status, and the whole body when it was asked for and could be read.
pub type Reply {
  Reply(status: Int, body: Option(BitArray))
}

/// The most bytes read after the headers, chunk framing included.
pub const body_limit = 65_536

/// One HTTPS request to the checked IP in `url`, verifying `host` against the
/// system's authorities, with the validated bearer `key`. No redirects. A body
/// comes back only when `read_body` asks, unfiltered: it may repeat the key.
pub fn authorised(
  url: String,
  host: String,
  key: String,
  method: String,
  body: Option(String),
  read_body: Bool,
  timeout_ms: Int,
) -> Result(#(Int, Option(BitArray)), Failure) {
  use roots <- result.try(
    download.authorities() |> result.replace_error(NoAnswer),
  )
  let call = Call(method:, body:, read_body:)
  request(url, host, key, call, timeout_ms, 443, roots)
  |> result.map(fn(reply) { #(reply.status, reply.body) })
}

pub fn request(
  url: String,
  host: String,
  key: String,
  call: Call,
  timeout_ms: Int,
  port: Int,
  roots: List(Dynamic),
) -> Result(Reply, Failure) {
  let target = case uri.parse(url) {
    Ok(uri.Uri(Some("https"), None, Some(ip), None, path, None, None)) ->
      parse_address(charlist.from_string(ip))
      |> result.map(fn(address) { #(address, path) })
      |> result.replace_error(NoAnswer)
    _ -> Error(NoAnswer)
  }
  use #(address, path) <- result.try(target)
  use _ <- result.try(
    application.start(["ssl"]) |> result.replace_error(NoAnswer),
  )
  let deadline = clock.monotonic_ms() + timeout_ms
  let options = [
    option("active", dynamic.bool(False)),
    option("mode", tag("binary")),
    option("packet", tag("http_bin")),
    option("packet_size", dynamic.int(8192)),
    option("log_level", tag("none")),
    option("send_timeout", dynamic.int(timeout_ms)),
    ..download.tls(host, roots)
  ]
  use socket <- result.try(
    connect(address, port, options, timeout_ms)
    |> result.replace_error(NoAnswer),
  )
  use <- exception.defer(fn() { close(socket, 0) })
  case send(socket, message(path, host, key, call)) == tag("ok") {
    True -> {
      use code <- result.map(status(socket, deadline))
      let wanted = call.read_body && call.method != "HEAD"
      case wanted && code != 204 && code != 304 {
        True -> Reply(code, option.from_result(answer(socket, deadline)))
        False -> Reply(code, None)
      }
    }
    False -> Error(NoAnswer)
  }
}

fn message(
  path: String,
  host: String,
  key: String,
  call: Call,
) -> List(String) {
  // Some servers refuse a write that does not say its length.
  let content = case call.body {
    None ->
      case list.contains(["POST", "PUT", "PATCH"], call.method) {
        True -> ["\r\nContent-Length: 0\r\n\r\n"]
        False -> ["\r\n\r\n"]
      }
    Some(body) -> [
      "\r\nContent-Type: application/json\r\nContent-Length: ",
      int.to_string(bit_array.byte_size(<<body:utf8>>)),
      "\r\n\r\n",
      body,
    ]
  }
  let encoding = case call.read_body {
    True -> "\r\nAccept-Encoding: identity"
    False -> ""
  }
  [
    call.method,
    " ",
    path,
    " HTTP/1.1\r\nHost: ",
    host,
    "\r\nUser-Agent: kumonren\r\nAuthorization: Bearer ",
    key,
    encoding,
    "\r\nConnection: close",
    ..content
  ]
}

fn status(socket: Socket, deadline: Int) -> Result(Int, Failure) {
  let left = deadline - clock.monotonic_ms()
  use <- bool.guard(left <= 0, Error(NoAnswer))
  case recv(socket, 0, left) {
    Ok(HttpResponse(_, code, _)) if code >= 200 && code <= 599 -> Ok(code)
    // After a 1xx OTP reads headers until HttpEoh, then a new status line.
    Ok(HttpResponse(_, code, _)) if code >= 100 && code < 200 && code != 101 ->
      status(socket, deadline)
    Ok(HttpHeader(..)) | Ok(HttpEoh) -> status(socket, deadline)
    Ok(HttpRequest(..)) | Ok(HttpError(..)) | Ok(HttpResponse(..)) | Error(_) ->
      Error(NoAnswer)
  }
}

/// The body did not arrive whole.
type Unread {
  Unread
}

/// How the end of a body is told.
type Framing {
  Length(Int)
  Chunked
  UntilClose
}

fn answer(socket: Socket, deadline: Int) -> Result(BitArray, Unread) {
  use framing <- result.try(headers(socket, deadline, UntilClose))
  let raw = setopts(socket, [option("packet", tag("raw"))])
  use <- bool.guard(raw != tag("ok"), Error(Unread))
  read(socket, deadline, framing, <<>>)
}

fn headers(
  socket: Socket,
  deadline: Int,
  framing: Framing,
) -> Result(Framing, Unread) {
  let left = deadline - clock.monotonic_ms()
  use <- bool.guard(left <= 0, Error(Unread))
  case recv(socket, 0, left) {
    Ok(HttpEoh) -> Ok(framing)
    Ok(HttpHeader(_, name, _, value)) -> {
      let text = decode.run(value, decode.string) |> result.unwrap("")
      headers(socket, deadline, framed(framing, name, text))
    }
    Ok(HttpRequest(..)) | Ok(HttpError(..)) | Ok(HttpResponse(..)) | Error(_) ->
      Error(Unread)
  }
}

/// Chunk framing counts before a declared length.
fn framed(framing: Framing, name: Dynamic, value: String) -> Framing {
  use <- bool.guard(name == tag("Transfer-Encoding"), Chunked)
  case name == tag("Content-Length") && framing == UntilClose {
    True ->
      int.parse(string.trim(value))
      |> result.map(Length)
      |> result.unwrap(UntilClose)
    False -> framing
  }
}

fn read(
  socket: Socket,
  deadline: Int,
  framing: Framing,
  so_far: BitArray,
) -> Result(BitArray, Unread) {
  let size = bit_array.byte_size(so_far)
  let whole = case framing {
    Length(length) if size >= length ->
      bit_array.slice(so_far, 0, length) |> result.replace_error(Unread)
    Chunked -> dechunk(so_far, <<>>)
    Length(_) | UntilClose -> Error(Unread)
  }
  case whole {
    Ok(body) -> Ok(body)
    Error(Unread) -> {
      let left = deadline - clock.monotonic_ms()
      use <- bool.guard(left <= 0 || size > body_limit, Error(Unread))
      case recv_raw(socket, 0, left) {
        Ok(more) ->
          read(socket, deadline, framing, bit_array.append(so_far, more))
        Error(reason) ->
          case framing == UntilClose && reason == tag("closed") {
            True -> Ok(so_far)
            False -> Error(Unread)
          }
      }
    }
  }
}

/// `Error` until the last chunk has arrived.
fn dechunk(input: BitArray, out: BitArray) -> Result(BitArray, Unread) {
  use #(line, rest) <- result.try(line(input, <<>>))
  use text <- result.try(
    bit_array.to_string(line) |> result.replace_error(Unread),
  )
  let digits = case string.split_once(text, ";") {
    Ok(#(digits, _)) -> digits
    Error(Nil) -> text
  }
  use size <- result.try(
    int.base_parse(string.trim(digits), 16) |> result.replace_error(Unread),
  )
  case size, rest {
    0, _ -> Ok(out)
    _, <<chunk:bytes-size(size), "\r\n", after:bytes>> if size > 0 ->
      dechunk(after, <<out:bits, chunk:bits>>)
    _, _ -> Error(Unread)
  }
}

fn line(
  input: BitArray,
  out: BitArray,
) -> Result(#(BitArray, BitArray), Unread) {
  case input {
    <<"\r\n", rest:bytes>> -> Ok(#(out, rest))
    <<byte, rest:bytes>> -> line(rest, <<out:bits, byte>>)
    _ -> Error(Unread)
  }
}

fn tag(name: String) -> Dynamic {
  atom.to_dynamic(atom.create(name))
}

fn option(name: String, value: Dynamic) -> Dynamic {
  dynamic.array([tag(name), value])
}

type Socket

type Packet {
  HttpResponse(Dynamic, Int, Dynamic)
  HttpRequest(Dynamic, Dynamic, Dynamic)
  HttpHeader(Int, Dynamic, Dynamic, Dynamic)
  HttpEoh
  HttpError(Dynamic)
}

@external(erlang, "inet", "parse_strict_address")
fn parse_address(ip: Charlist) -> Result(Dynamic, Dynamic)

@external(erlang, "ssl", "connect")
fn connect(
  address: Dynamic,
  port: Int,
  options: List(Dynamic),
  timeout_ms: Int,
) -> Result(Socket, Dynamic)

@external(erlang, "ssl", "send")
fn send(socket: Socket, data: List(String)) -> Dynamic

@external(erlang, "ssl", "recv")
fn recv(socket: Socket, count: Int, timeout_ms: Int) -> Result(Packet, Dynamic)

@external(erlang, "ssl", "recv")
fn recv_raw(
  socket: Socket,
  count: Int,
  timeout_ms: Int,
) -> Result(BitArray, Dynamic)

@external(erlang, "ssl", "setopts")
fn setopts(socket: Socket, options: List(Dynamic)) -> Dynamic

@external(erlang, "ssl", "close")
fn close(socket: Socket, timeout_ms: Int) -> Dynamic
