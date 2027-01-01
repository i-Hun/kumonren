//// The gate's side of the connection to the proxy behind it.

import gleam/bit_array
import gleam/bool
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import launcher/connect_request
import mug

/// The head of the answer, and the reason that follows a refusal.
const head_limit = 8192

const connect_ms = 10_000

/// A refusal of the proxy behind is short and comes at once.
const rest_ms = 1000

/// The head of the answer of the proxy behind, with what came along.
pub type Answer {
  Agreed(BitArray)
  Denied(BitArray)
  /// It tried and did not get there, such as a host that is down.
  Missed(BitArray)
}

/// The proxy behind gave no answer that could be read.
pub type Failure {
  NoTunnel
}

/// Asks for a tunnel to this host, `name` or `name:port`, with a request of
/// our own.
pub fn greet(
  proxy: String,
  port: Int,
  host: String,
) -> Result(#(mug.Socket, Answer), Failure) {
  let authority = case string.contains(host, ":") {
    True -> host
    False -> host <> ":443"
  }
  let greeting =
    "CONNECT " <> authority <> " HTTP/1.1\r\nHost: " <> authority <> "\r\n\r\n"
  let options =
    mug.new(proxy, port:)
    |> mug.timeout(milliseconds: connect_ms)
  use socket <- result.try(
    mug.connect(options) |> result.replace_error(NoTunnel),
  )
  let answered = {
    use _ <- result.try(
      mug.send(socket, <<greeting:utf8>>) |> result.replace_error(NoTunnel),
    )
    answer_of(socket, <<>>)
  }
  case answered {
    Ok(answer) -> Ok(#(socket, answer))
    Error(NoTunnel) -> {
      let _ = mug.shutdown(socket)
      Error(NoTunnel)
    }
  }
}

fn answer_of(socket: mug.Socket, seen: BitArray) -> Result(Answer, Failure) {
  case connect_request.split(seen, <<>>) {
    Some(_) ->
      case seen {
        <<"HTTP/1.":utf8, _, " 2":utf8, _:bytes>> -> Ok(Agreed(seen))
        // Smokescreen's answer to a host or an address that its rules forbid.
        <<"HTTP/1.":utf8, _, " 407":utf8, _:bytes>> -> Ok(Denied(seen))
        _ -> Ok(Missed(seen))
      }
    None -> {
      use <- bool.guard(bit_array.byte_size(seen) > head_limit, Error(NoTunnel))
      use bytes <- result.try(
        mug.receive(socket, timeout_milliseconds: connect_ms)
        |> result.replace_error(NoTunnel),
      )
      answer_of(socket, bit_array.append(seen, bytes))
    }
  }
}

/// The reason that follows such an answer, up to a limit.
pub fn remaining(socket: mug.Socket, seen: BitArray) -> BitArray {
  case bit_array.byte_size(seen) > head_limit {
    True -> seen
    False ->
      case mug.receive(socket, timeout_milliseconds: rest_ms) {
        Ok(bytes) -> remaining(socket, bit_array.append(seen, bytes))
        Error(_) -> seen
      }
  }
}
