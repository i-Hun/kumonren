//// A GET with `httpc` to an address that the caller has checked. The name of
//// the server is still the one that TLS verifies.

import ffi/clock
import ffi/http_messages
import gleam/bit_array
import gleam/dynamic.{type Dynamic}
import gleam/erlang/atom
import gleam/erlang/charlist.{type Charlist}
import gleam/erlang/process
import gleam/int
import gleam/result

pub type Failure {
  /// The body is larger than the limit.
  PastLimit
  /// No connection, no verified server, no complete answer in time.
  NoAnswer
}

/// `url` holds the address to connect to; `host` goes into the `Host` header,
/// the TLS handshake and the check of the certificate. The reply is its status
/// and, for status 200, a body of at most `limit` bytes. No redirect is
/// followed.
pub fn get(
  url url: String,
  host host: String,
  limit limit: Int,
  timeout_ms timeout_ms: Int,
) -> Result(#(Int, BitArray), Failure) {
  use _ <- result.try(http_messages.start() |> result.replace_error(NoAnswer))
  let answers = process.new_subject()
  let reader =
    process.spawn_unlinked(fn() {
      let selector =
        process.new_selector() |> process.select_other(http_messages.event)
      let deadline = clock.monotonic_ms() + timeout_ms
      process.send(answers, read(selector, deadline, <<>>, limit))
    })
  let monitor = process.monitor(reader)
  let headers = [
    #("host", host),
    #("user-agent", "kumonren"),
    #("connection", "close"),
  ]
  let server_name =
    dynamic.array([
      atom.to_dynamic(atom.create("server_name_indication")),
      charlist_to_dynamic(charlist.from_string(host)),
    ])
  let options = [
    #(atom.create("ssl"), dynamic.list([server_name, ..verify_options(True)])),
    ..http_messages.request_options(timeout_ms)
  ]
  let sent =
    http_messages.httpc_request(
      atom.create("get"),
      #(charlist.from_string(url), http_messages.request_headers(headers)),
      options,
      http_messages.client_options([
        #("sync", dynamic.bool(False)),
        #("stream", atom.to_dynamic(atom.create("self"))),
        #("receiver", http_messages.pid_to_dynamic(reader)),
      ]),
    )
    |> http_messages.request_id
    |> result.replace_error(NoAnswer)
  let answer = {
    use request_id <- result.try(sent)
    let answer =
      process.new_selector()
      |> process.select(answers)
      |> process.select_specific_monitor(monitor, fn(_) { Error(NoAnswer) })
      |> process.selector_receive(timeout_ms + http_messages.fold_grace_ms)
      |> result.unwrap(Error(NoAnswer))
    case answer {
      Ok(_) -> Nil
      Error(_) -> http_messages.cancel(request_id)
    }
    answer
  }
  process.demonitor_process(monitor)
  process.kill(reader)
  answer
}

fn read(
  selector: process.Selector(http_messages.Event),
  deadline: Int,
  body: BitArray,
  limit: Int,
) -> Result(#(Int, BitArray), Failure) {
  let left = int.max(0, deadline - clock.monotonic_ms())
  case process.selector_receive(selector, left) {
    Error(Nil) -> Error(NoAnswer)
    Ok(http_messages.Whole(#(status, _, _))) -> Ok(#(status, <<>>))
    Ok(http_messages.Part(bytes)) -> {
      let body = <<body:bits, bytes:bits>>
      case bit_array.byte_size(body) > limit {
        True -> Error(PastLimit)
        False -> read(selector, deadline, body, limit)
      }
    }
    Ok(http_messages.Finished) -> Ok(#(200, body))
    Ok(http_messages.Failed(_)) -> Error(NoAnswer)
    Ok(http_messages.Started(_)) | Ok(http_messages.Unknown) ->
      read(selector, deadline, body, limit)
  }
}

/// Verifies the chain against the certificates of the system and the name as
/// HTTPS does.
@external(erlang, "httpc", "ssl_verify_host_options")
fn verify_options(verify: Bool) -> List(Dynamic)

@external(erlang, "gleam_stdlib", "identity")
fn charlist_to_dynamic(text: Charlist) -> Dynamic
