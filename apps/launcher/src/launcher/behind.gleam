//// The gate's side of the connection to the proxy behind it.

import gleam/bit_array
import gleam/option.{None, Some}
import gleam/result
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
}

/// Asks for a tunnel to this host, with a request of our own.
pub fn greet(
  proxy: String,
  port: Int,
  host: String,
) -> Result(#(mug.Socket, Answer), Nil) {
  let authority = host <> ":" <> "443"
  let greeting =
    "CONNECT " <> authority <> " HTTP/1.1\r\nHost: " <> authority <> "\r\n\r\n"
  let options =
    mug.new(proxy, port:)
    |> mug.timeout(milliseconds: connect_ms)
  use socket <- result.try(mug.connect(options) |> result.replace_error(Nil))
  let answered = {
    use _ <- result.try(
      mug.send(socket, <<greeting:utf8>>) |> result.replace_error(Nil),
    )
    answer_of(socket, <<>>)
  }
  case answered {
    Ok(answer) -> Ok(#(socket, answer))
    Error(Nil) -> {
      let _ = mug.shutdown(socket)
      Error(Nil)
    }
  }
}

fn answer_of(socket: mug.Socket, seen: BitArray) -> Result(Answer, Nil) {
  case connect_request.split(seen, <<>>) {
    Some(_) ->
      case seen {
        <<"HTTP/1.":utf8, _, " 2":utf8, _:bytes>> -> Ok(Agreed(seen))
        _ -> Ok(Denied(seen))
      }
    None -> {
      use <- guard(bit_array.byte_size(seen) <= head_limit)
      use bytes <- result.try(
        mug.receive(socket, timeout_milliseconds: connect_ms)
        |> result.replace_error(Nil),
      )
      answer_of(socket, bit_array.append(seen, bytes))
    }
  }
}

fn guard(holds: Bool, next: fn() -> Result(a, Nil)) -> Result(a, Nil) {
  case holds {
    True -> next()
    False -> Error(Nil)
  }
}

/// The reason that follows a refusal, up to a limit.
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
