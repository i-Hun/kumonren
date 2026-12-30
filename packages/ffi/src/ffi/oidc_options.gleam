//// The options that the bridge to `oidcc` gives with its calls.

import gleam/dynamic.{type Dynamic}
import gleam/erlang/atom.{type Atom}
import gleam/list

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
/// the endpoints we asked for rather than replaying them at a redirect.
pub fn request_options(timeout_ms: Int) -> Dynamic {
  named([
    #("timeout", dynamic.int(timeout_ms)),
    #(
      "http_adapter",
      dynamic.array([
        atom.to_dynamic(atom.create("ffi@oidc_options")),
        named([]),
      ]),
    ),
  ])
}

/// `oidcc_http_adapter` has no redirect option for its default adapter.
pub fn request(
  method: Atom,
  target: Dynamic,
  http_options: List(#(Atom, Dynamic)),
  request_options: Dynamic,
  _config: Dynamic,
) -> Result(Dynamic, Dynamic) {
  http_request(
    method,
    target,
    [#(atom.create("autoredirect"), dynamic.bool(False)), ..http_options],
    request_options,
    atom.create("default"),
  )
}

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
