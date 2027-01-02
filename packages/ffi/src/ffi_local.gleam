//// HTTP to a server on a Unix socket of this computer, such as the one of
//// Docker, through a profile of `httpc` for each socket.

import ffi/http_messages
import gleam/bit_array
import gleam/dynamic.{type Dynamic}
import gleam/erlang/atom.{type Atom}
import gleam/erlang/charlist
import gleam/option.{type Option, None, Some}
import gleam/result

/// Why there is no reply.
pub type Failure {
  /// Nobody listens, or the socket is closed to us. Nothing was sent.
  NotConnected
  /// The server may still have done the work.
  TimedOut
  Broken
  TooLong
}

type Body {
  Body(BitArray)
  PastLimit
}

/// The status and the body, which may have `limit` bytes. A body without a
/// length ends with the connection, so the caller checks that it is whole. Every
/// request has its own connection.
pub fn request(
  socket socket: String,
  method method: String,
  path path: String,
  json json: Option(String),
  timeout_ms timeout_ms: Int,
  limit limit: Int,
) -> Result(#(Int, BitArray), Failure) {
  use _ <- result.try(http_messages.start() |> result.replace_error(Broken))
  use profile <- result.try(profile(socket))
  let url = charlist.from_string("http://localhost" <> path)
  let headers = http_messages.request_headers([#("connection", "close")])
  let request = case json {
    None -> to_dynamic(#(url, headers))
    Some(json) -> {
      let kind = charlist.from_string("application/json")
      to_dynamic(#(url, headers, kind, <<json:utf8>>))
    }
  }
  let answer =
    http_messages.stream_locally(
      profile,
      atom.create(method),
      request,
      timeout_ms,
      Body(<<>>),
      fn(body, _headers, bytes) { added(body, bytes, limit) },
    )
  case answer {
    Ok(http_messages.Unfolded(#(status, _headers, body))) ->
      whole(status, added(Body(<<>>), body, limit))
    Ok(http_messages.Folded(body)) -> whole(200, body)
    Error(http_messages.TimedOut) -> Error(TimedOut)
    Error(http_messages.NotConnected) -> Error(NotConnected)
    Error(http_messages.TlsRefused) | Error(http_messages.Broken) ->
      Error(Broken)
  }
}

fn added(body: Body, bytes: BitArray, limit: Int) -> Body {
  case body {
    PastLimit -> PastLimit
    Body(before) ->
      case bit_array.byte_size(before) + bit_array.byte_size(bytes) > limit {
        True -> PastLimit
        False -> Body(bit_array.append(before, bytes))
      }
  }
}

fn whole(status: Int, body: Body) -> Result(#(Int, BitArray), Failure) {
  case body {
    Body(bytes) -> Ok(#(status, bytes))
    PastLimit -> Error(TooLong)
  }
}

/// A socket is a setting of the operator, so these atoms are few.
fn profile(socket: String) -> Result(Atom, Failure) {
  use profile <- result.try(
    http_messages.profile("local:" <> socket) |> result.replace_error(Broken),
  )
  let options = [
    #(atom.create("ipfamily"), atom.to_dynamic(atom.create("local"))),
    #(atom.create("unix_socket"), to_dynamic(charlist.from_string(socket))),
  ]
  case set_options(options, profile) == atom.to_dynamic(atom.create("ok")) {
    True -> Ok(profile)
    False -> Error(Broken)
  }
}

@external(erlang, "gleam_stdlib", "identity")
fn to_dynamic(value: a) -> Dynamic

@external(erlang, "httpc", "set_options")
fn set_options(options: List(#(Atom, Dynamic)), profile: Atom) -> Dynamic
