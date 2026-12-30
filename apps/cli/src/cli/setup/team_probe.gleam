//// Live checks at addresses the operator chose. The transports follow no redirects.

import cli/config
import cli/setup/team_input.{type Problem, Invalid, ProbeFailed}
import ffi
import gleam/bit_array
import gleam/bool
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/result
import gleam/string

const timeout_ms = 5000

pub fn public_address(
  trust: ffi.Authorities,
  url: String,
) -> Result(Nil, Problem) {
  // Before setup the proxy may have no backend. Receiving an HTTP response is
  // enough to prove DNS, connectivity and TLS for this address, not readiness.
  ffi.http_trusting(trust, ffi.HttpGet, url <> "/healthz", [], timeout_ms)
  |> result.replace(Nil)
  |> result.replace_error(ProbeFailed("Public address (DNS/TLS)"))
}

type Discovery {
  Discovery(
    issuer: String,
    authorize: String,
    token: String,
    jwks: String,
    auth_methods: List(String),
    grants: List(String),
    responses: List(String),
  )
}

fn discovery() -> decode.Decoder(Discovery) {
  use issuer <- decode.field("issuer", decode.string)
  use authorize <- decode.field("authorization_endpoint", decode.string)
  use token <- decode.field("token_endpoint", decode.string)
  use jwks <- decode.field("jwks_uri", decode.string)
  use auth_methods <- decode.optional_field(
    "token_endpoint_auth_methods_supported",
    ["client_secret_basic"],
    decode.list(decode.string),
  )
  use grants <- decode.optional_field(
    "grant_types_supported",
    ["authorization_code"],
    decode.list(decode.string),
  )
  use responses <- decode.optional_field(
    "response_types_supported",
    ["code"],
    decode.list(decode.string),
  )
  decode.success(Discovery(
    issuer:,
    authorize:,
    token:,
    jwks:,
    auth_methods:,
    grants:,
    responses:,
  ))
}

pub fn issuer(trust: ffi.Authorities, url: String) -> Result(Nil, Problem) {
  let failed = ProbeFailed("Sign-in discovery (DNS/TLS)")
  let endpoint =
    config.without_slash(url) <> "/.well-known/openid-configuration"
  use body <- result.try(fetch(trust, ffi.HttpGet, endpoint, [], failed))
  use document <- result.try(
    json.parse(body, discovery()) |> result.replace_error(failed),
  )
  use <- bool.guard(
    document.issuer != url,
    Error(Invalid("issuer returned by discovery")),
  )
  use _ <- result.try(
    list.try_map([document.authorize, document.token, document.jwks], fn(url) {
      team_input.address(
        url,
        "HTTPS endpoint returned by sign-in discovery",
        True,
      )
    }),
  )
  let supported =
    list.contains(document.grants, "authorization_code")
    && list.contains(document.responses, "code")
    && list.any(document.auth_methods, fn(method) {
      method == "client_secret_basic" || method == "client_secret_post"
    })
  case supported {
    True -> Ok(Nil)
    False -> Error(Invalid("authorization-code sign-in with a client secret"))
  }
}

pub fn model(
  trust: ffi.Authorities,
  url: String,
  name: String,
  headers: List(#(String, String)),
) -> Result(Nil, Problem) {
  let body =
    json.object([
      #("model", json.string(name)),
      #(
        "messages",
        json.array(
          [
            json.object([
              #("role", json.string("user")),
              #("content", json.string("Reply with one word: ready.")),
            ]),
          ],
          fn(message) { message },
        ),
      ),
      #("max_tokens", json.int(32)),
      #("stream", json.bool(False)),
    ])
    |> json.to_string
  let failed = ProbeFailed("Model (DNS/TLS and short answer)")
  let endpoint = config.without_slash(url) <> "/chat/completions"
  let method = ffi.HttpPost("application/json", bit_array.from_string(body))
  use answer <- result.try(fetch(trust, method, endpoint, headers, failed))
  use words <- result.try(
    json.parse(answer, reply()) |> result.replace_error(failed),
  )
  case list.any(words, fn(text) { string.trim(text) != "" }) {
    True -> Ok(Nil)
    False -> Error(failed)
  }
}

fn reply() -> decode.Decoder(List(String)) {
  use words <- decode.field(
    "choices",
    decode.list(decode.at(["message", "content"], decode.string)),
  )
  use input <- decode.subfield(["usage", "prompt_tokens"], decode.int)
  use output <- decode.subfield(["usage", "completion_tokens"], decode.int)
  case input >= 0 && output > 0 {
    True -> decode.success(words)
    False -> decode.failure(words, "token counts")
  }
}

fn fetch(
  trust: ffi.Authorities,
  method: ffi.HttpMethod,
  url: String,
  headers: List(#(String, String)),
  failure: Problem,
) -> Result(String, Problem) {
  case ffi.http_trusting(trust, method, url, headers, timeout_ms) {
    Ok(#(200, _, bytes)) ->
      bit_array.to_string(bytes) |> result.replace_error(failure)
    _ -> Error(failure)
  }
}
