//// What the adapters of a paid server share: the check of its address and key,
//// one POST and one GET. None is repeated here: the bridge sends once, follows no
//// redirect and verifies TLS.

import ffi
import gleam/bit_array
import gleam/bool
import gleam/erlang/process
import gleam/http
import gleam/http/request.{type Request}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri
import models/complete/series
import models/domain
import models/ports

/// Guard the final dispatch after reservation, including retries and a spare.
/// Streaming stays in the calling process and has its own visibility check.
pub fn before_send(
  provider: ports.Provider,
  spare: Option(series.Spare),
  allowed: fn() -> Bool,
) -> #(ports.Provider, Option(series.Spare)) {
  let guard = fn(server: ports.Provider) {
    ports.Provider(send: fn(request) {
      use <- bool.guard(
        !allowed(),
        Error(ports.Interrupted(domain.Lost("cancelled"))),
      )
      server.send(request)
    })
  }
  #(
    guard(provider),
    option.map(spare, fn(other) {
      series.Spare(..other, provider: guard(other.provider))
    }),
  )
}

/// Checks permission again at each send, even for an already reserved request.
pub fn guarded_provider(
  provider: ports.Provider,
  allowed: fn() -> Bool,
) -> ports.Provider {
  ports.Provider(send: fn(request) {
    let cancelled = ports.Interrupted(domain.Lost("cancelled"))
    use <- bool.guard(when: !allowed(), return: Error(cancelled))
    // The streaming bridge has a separate reader that may still call `show`.
    use <- bool.guard(
      when: request.show != None,
      return: Error(
        ports.Interrupted(domain.Unusable("streaming_not_supported")),
      ),
    )
    run(
      send: fn() { provider.send(request) },
      wait: fn(down) { wait_while_allowed(down, allowed) },
      stopped: cancelled,
      crashed: ports.Interrupted(domain.Lost("connection")),
    )
  })
}

fn wait_while_allowed(
  down: process.Selector(Nil),
  allowed: fn() -> Bool,
) -> Bool {
  case process.selector_receive(down, within: 100) {
    Ok(Nil) -> True
    Error(Nil) ->
      case allowed() {
        False -> False
        True -> wait_while_allowed(down, allowed)
      }
  }
}

/// Join the worker before reading its single reply. Even on cancellation a
/// reply may have arrived while checking permission; never leave it behind.
fn run(
  send send: fn() -> Result(a, failure),
  wait wait: fn(process.Selector(Nil)) -> Bool,
  stopped stopped: failure,
  crashed crashed: failure,
) -> Result(a, failure) {
  let reply = process.new_subject()
  let worker = owned(fn() { process.send(reply, send()) })
  let down =
    process.new_selector()
    |> process.select_specific_monitor(process.monitor(worker), fn(_) { Nil })
  case wait(down) {
    True -> process.receive(reply, within: 0) |> result.unwrap(Error(crashed))
    False -> {
      process.kill(worker)
      process.selector_receive_forever(down)
      let _ = process.receive(reply, within: 0)
      Error(stopped)
    }
  }
}

/// A blocking send cannot watch for the death of its caller. Install both
/// monitors before letting it start. A crash of the send never kills the caller.
fn owned(send: fn() -> Nil) -> process.Pid {
  let owner = process.self()
  process.spawn_unlinked(fn() {
    let worker = process.self()
    let ready = process.new_subject()
    process.spawn_unlinked(fn() {
      let selector =
        process.new_selector()
        |> process.select_specific_monitor(process.monitor(owner), fn(_) {
          process.kill(worker)
        })
        |> process.select_specific_monitor(process.monitor(worker), fn(_) {
          Nil
        })
      process.send(ready, Nil)
      process.selector_receive_forever(selector)
    })
    process.receive_forever(ready)
    case process.is_alive(owner) {
      True -> send()
      False -> Nil
    }
  })
}

/// Time on top of the timeout of the client before the call is given up.
pub const grace_ms = 1000

/// The value that cannot be used.
pub type Invalid {
  InvalidUrl
  InvalidKey
  InvalidTimeout
  /// Of a model request only.
  InvalidEffort
}

/// The name of the argument of `request`.
pub fn field(invalid: Invalid) -> String {
  case invalid {
    InvalidUrl -> "url"
    InvalidKey -> "key"
    InvalidTimeout -> "timeout_ms"
    InvalidEffort -> "effort"
  }
}

/// A POST to `path` under `url`, which goes up to the version, such as
/// `https://host/v1`. Nothing is sent, so a wrong key shows only later.
pub fn request(
  url url: String,
  key key: String,
  timeout_ms timeout_ms: Int,
  path path: String,
) -> Result(Request(String), Invalid) {
  use base <- result.try(request.to(url) |> result.replace_error(InvalidUrl))
  use <- bool.guard(
    // The client gets a URL, where an IPv6 address would need brackets.
    when: base.host == ""
      || string.contains(base.host, ":")
      || base.query != None
      || option.unwrap(base.port, 1) > 65_535,
    return: Error(InvalidUrl),
  )
  use <- bool.guard(when: !is_token(key), return: Error(InvalidKey))
  use <- bool.guard(when: timeout_ms < 1, return: Error(InvalidTimeout))
  base
  |> request.set_method(http.Post)
  |> request.set_path(trim_slashes(base.path) <> path)
  |> request.set_header("authorization", "Bearer " <> key)
  // A reused connection lets the client send a request a second time.
  |> request.set_header("connection", "close")
  |> Ok
}

/// Printable ASCII without spaces: anything else could add a header.
pub fn is_token(text: String) -> Bool {
  text != ""
  && list.all(string.to_utf_codepoints(text), fn(codepoint) {
    let code = string.utf_codepoint_to_int(codepoint)
    code > 32 && code < 127
  })
}

fn trim_slashes(path: String) -> String {
  case string.ends_with(path, "/") {
    True -> trim_slashes(string.drop_end(path, 1))
    False -> path
  }
}

/// Sends in a process of its own: a late message of the client does not reach
/// the caller, and the call ends in time whatever the client does.
pub fn send(
  to: Request(body),
  content_type content_type: String,
  body body: BitArray,
  timeout_ms timeout_ms: Int,
) -> Result(ffi.HttpReply, domain.Failure) {
  let url = address(to)
  let headers = to.headers
  run(
    send: fn() {
      ffi.http_post(url:, headers:, content_type:, body:, timeout_ms:)
      |> result.map_error(failure)
    },
    wait: fn(down) {
      process.selector_receive(down, within: timeout_ms + grace_ms) == Ok(Nil)
    },
    stopped: domain.Lost("timeout"),
    crashed: domain.Lost("connection"),
  )
}

/// A GET with the headers of `from`: its status and, for status 200, a body of
/// at most `limit` bytes. Of a larger one no more than that is kept.
pub fn get(
  from: Request(body),
  limit limit: Int,
  timeout_ms timeout_ms: Int,
) -> Result(#(Int, BitArray), domain.Failure) {
  let answer =
    ffi.http_get_stream(
      url: address(from),
      headers: from.headers,
      timeout_ms:,
      from: #(None, Some(<<>>)),
      with: fn(state: #(Option(Int), Option(BitArray)), headers, bytes) {
        let stated =
          list.key_find(headers, "content-length") |> result.try(int.parse)
        // `None` once it is too large.
        let body =
          option.then(state.1, fn(body) {
            let size = bit_array.byte_size(body) + bit_array.byte_size(bytes)
            use <- bool.guard(size > limit, None)
            Some(<<body:bits, bytes:bits>>)
          })
        #(option.from_result(stated), body)
      },
    )
  case answer {
    Error(error) -> Error(failure(error))
    Ok(ffi.HttpWhole(#(status, _, _))) -> Ok(#(status, <<>>))
    Ok(ffi.HttpStreamed(#(_, None))) -> Error(domain.Lost("reply_too_large"))
    Ok(ffi.HttpStreamed(#(stated, Some(body)))) -> {
      let size = bit_array.byte_size(body)
      // A connection that broke looks like the end.
      case option.unwrap(stated, size) == size {
        True -> Ok(#(200, body))
        False -> Error(domain.Lost("connection"))
      }
    }
  }
}

pub fn address(to: Request(body)) -> String {
  // `to_uri` ignores the body.
  request.to_uri(to) |> uri.to_string
}

/// `tls` did not let the request leave and a repeat cannot fix a certificate;
/// no connection at all may be repeated.
pub fn failure(error: ffi.HttpFailure) -> domain.Failure {
  case error {
    ffi.HttpTimeout -> domain.Lost("timeout")
    ffi.HttpTls -> domain.Unusable("tls")
    ffi.HttpUnreachable -> domain.NotConnected
    ffi.HttpBroken -> domain.Lost("connection")
  }
}
