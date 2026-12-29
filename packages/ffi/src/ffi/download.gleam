//// A GET with `httpc` to an address that the caller has checked. The name of
//// the server is still the one that TLS verifies.

import exception
import ffi/clock
import ffi/http_messages
import gleam/bit_array
import gleam/dynamic.{type Dynamic}
import gleam/erlang/atom.{type Atom}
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
  use roots <- result.try(authorities())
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
  let options = [
    #(atom.create("ssl"), dynamic.list(tls(host, roots))),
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

/// Like `httpc:ssl_verify_host_options(true)`, with explicit roots and SNI.
/// The peer is verified by name even though the socket connects by address.
pub fn tls(host: String, roots: List(Dynamic)) -> List(Dynamic) {
  let name =
    dynamic.array([
      tag("server_name_indication"),
      charlist_to_dynamic(charlist.from_string(host)),
    ])
  [name, ..verified(roots)]
}

/// `httpc:ssl_verify_host_options(true)` with explicit roots.
pub fn verified(roots: List(Dynamic)) -> List(Dynamic) {
  let match =
    dynamic.array([tag("match_fun"), match_hostname(atom.create("https"))])
  [
    dynamic.array([tag("verify"), tag("verify_peer")]),
    dynamic.array([tag("cacerts"), dynamic.list(roots)]),
    dynamic.array([tag("customize_hostname_check"), dynamic.list([match])]),
  ]
}

fn tag(name: String) -> Dynamic {
  atom.to_dynamic(atom.create(name))
}

/// `public_key` raises when the system trust store cannot be loaded.
pub fn authorities() -> Result(List(Dynamic), Failure) {
  exception.rescue(system_roots) |> result.replace_error(NoAnswer)
}

@external(erlang, "public_key", "cacerts_get")
fn system_roots() -> List(Dynamic)

@external(erlang, "public_key", "pkix_verify_hostname_match_fun")
fn match_hostname(protocol: Atom) -> Dynamic

@external(erlang, "gleam_stdlib", "identity")
fn charlist_to_dynamic(text: Charlist) -> Dynamic
