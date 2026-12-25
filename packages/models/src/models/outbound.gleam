//// What the adapters of a paid server share: the check of its address and key,
//// and one POST. It is never repeated: the bridge sends once, follows no
//// redirect and verifies TLS.

import ffi
import gleam/bool
import gleam/erlang/process
import gleam/http
import gleam/http/request.{type Request}
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/uri
import models/domain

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
fn is_token(text: String) -> Bool {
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
  let inbox = process.new_subject()
  let url = address(to)
  let headers = to.headers
  let caller =
    process.spawn_unlinked(fn() {
      let sent =
        ffi.http_post(url:, headers:, content_type:, body:, timeout_ms:)
      process.send(inbox, Some(sent))
    })
  let monitor = process.monitor(caller)
  let selector =
    process.new_selector()
    |> process.select(inbox)
    |> process.select_specific_monitor(monitor, fn(_) { None })
  let received =
    process.selector_receive(from: selector, within: timeout_ms + grace_ms)
  process.demonitor_process(monitor)
  case received {
    Ok(Some(Ok(response))) -> Ok(response)
    Ok(Some(Error(error))) -> Error(failure(error))
    Ok(None) -> Error(domain.Lost("connection"))
    Error(Nil) -> {
      process.kill(caller)
      Error(domain.Lost("timeout"))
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
