//// The options that the bridge to `oidcc` gives with its calls.

import gleam/bit_array
import gleam/bool
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode
import gleam/erlang/atom.{type Atom}
import gleam/list
import gleam/result
import gleam/string

/// Some providers do what we need and do not say it: Microsoft Entra ID names
/// neither refresh tokens nor PKCE, and `oidcc` would then use neither. A provider
/// that really has no PKCE ignores its fields, as OAuth demands.
pub fn always_known() -> Dynamic {
  let texts = fn(values) { dynamic.list(list.map(values, dynamic.string)) }
  dynamic.properties([
    #(
      dynamic.string("grant_types_supported"),
      texts(["authorization_code", "refresh_token"]),
    ),
    #(dynamic.string("code_challenge_methods_supported"), texts(["S256"])),
  ])
}

/// How the client proves its secret. By itself `oidcc` prefers a token signed
/// with the secret when the provider knows how to read one, and a provider such as
/// Keycloak refuses it from a client that has only a secret.
pub fn secret_methods() -> Dynamic {
  list.map(["client_secret_post", "client_secret_basic"], fn(method) {
    atom.to_dynamic(atom.create(method))
  })
  |> dynamic.list
}

/// For each request to the provider. Keep tokens and client credentials on
/// the endpoints we asked for rather than replaying them at a redirect. The
/// settings of the provider name those endpoints: an issuer with HTTPS may not
/// name one without.
pub fn request_options(timeout_ms: Int, issuer: String) -> Dynamic {
  named([
    #("timeout", dynamic.int(timeout_ms)),
    #(
      "http_adapter",
      dynamic.array([
        atom.to_dynamic(atom.create("ffi@oidc_options")),
        transport(issuer),
      ]),
    ),
  ])
}

/// What `request` is told about the provider it asks.
pub fn transport(issuer: String) -> Dynamic {
  named([#("https_only", dynamic.bool(secure(issuer)))])
}

/// Where the browser goes to sign in, or why it may not. The transport does not
/// see this address: we send no request to it.
pub fn browser_address(
  issuer: String,
  bytes: BitArray,
  untrusted: fn(String) -> failure,
) -> Result(String, failure) {
  use address <- result.try(
    bit_array.to_string(bytes) |> result.replace_error(untrusted("address")),
  )
  use <- bool.guard(
    secure(issuer) && !secure(address),
    Error(untrusted("insecure_endpoint")),
  )
  Ok(address)
}

fn secure(address: String) -> Bool {
  string.starts_with(string.lowercase(address), "https://")
}

/// `oidcc_http_adapter` has no redirect option for its default adapter.
pub fn request(
  method: Atom,
  target: Dynamic,
  http_options: List(#(Atom, Dynamic)),
  request_options: Dynamic,
  config: Dynamic,
) -> Result(Dynamic, Dynamic) {
  let https_only =
    decode.run(config, decode.at([atom.create("https_only")], decode.bool))
    == Ok(True)
  use <- bool.guard(
    https_only && !secure(address(target)),
    Error(atom.to_dynamic(atom.create("insecure_endpoint"))),
  )
  http_request(
    method,
    target,
    [#(atom.create("autoredirect"), dynamic.bool(False)), ..http_options],
    request_options,
    atom.create("default"),
  )
}

/// The URL of the request, which is `{Url, ..}`.
fn address(target: Dynamic) -> String {
  decode.run(target, decode.at([0], decode.dynamic))
  |> result.try(fn(url) {
    bit_array.to_string(binary(url)) |> result.replace_error([])
  })
  |> result.unwrap("")
}

@external(erlang, "unicode", "characters_to_binary")
fn binary(text: Dynamic) -> BitArray

@external(erlang, "httpc", "request")
fn http_request(
  method: Atom,
  target: Dynamic,
  http_options: List(#(Atom, Dynamic)),
  request_options: Dynamic,
  profile: Atom,
) -> Result(Dynamic, Dynamic)

/// A map with atoms as keys.
pub fn named(options: List(#(String, Dynamic))) -> Dynamic {
  list.map(options, fn(option) {
    #(atom.to_dynamic(atom.create(option.0)), option.1)
  })
  |> dynamic.properties
}
