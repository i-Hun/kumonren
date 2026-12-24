//// How a person signs in at the provider of an MCP server: OAuth 2.1 with PKCE,
//// for a client without a secret, as MCP asks. The provider gives a grant, and it
//// is the key of this person.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dynamic/decode.{type Decoder}
import gleam/json
import gleam/list
import gleam/option.{type Option, None}
import gleam/result
import gleam/string
import gleam/uri
import mcp_hub/catalog.{type SignIn}
import mcp_hub/ports
import mcp_hub/vault

/// One try. It stays in a cookie of the browser that began, so nobody else can
/// finish it.
pub opaque type Attempt {
  Attempt(server: String, secret: String)
}

pub fn new(server: String) -> Attempt {
  Attempt(server:, secret: encode(crypto.strong_random_bytes(32)))
}

/// The name of a server has no dot.
pub fn to_text(attempt: Attempt) -> String {
  attempt.server <> "." <> attempt.secret
}

pub fn from_text(text: String) -> Result(Attempt, Nil) {
  use #(server, secret) <- result.map(string.split_once(text, "."))
  Attempt(server:, secret:)
}

pub fn server(attempt: Attempt) -> String {
  attempt.server
}

/// The provider sends it back with the browser. It fits only this person and the
/// addresses that the server has now.
pub fn state(
  attempt: Attempt,
  person: String,
  url: String,
  sign_in: SignIn,
) -> String {
  let catalog.SignIn(authorization_endpoint:, token_endpoint:, client_id:, ..) =
    sign_in
  value_for(attempt, [
    "state",
    url,
    authorization_endpoint,
    token_endpoint,
    client_id,
    person,
  ])
}

/// The page of the provider where the person allows it.
pub fn address(
  attempt: Attempt,
  person: String,
  url: String,
  sign_in: SignIn,
  redirect_uri: String,
) -> String {
  let challenge =
    crypto.hash(crypto.Sha256, <<verifier(attempt):utf8>>) |> encode
  let scope = case sign_in.scope {
    "" -> []
    scope -> [#("scope", scope)]
  }
  sign_in.authorization_endpoint
  <> "?"
  <> uri.query_to_string([
    #("response_type", "code"),
    #("client_id", sign_in.client_id),
    #("redirect_uri", redirect_uri),
    #("state", state(attempt, person, url, sign_in)),
    #("code_challenge", challenge),
    #("code_challenge_method", "S256"),
    #("resource", url),
    ..scope
  ])
}

/// What the provider gave. The address and the client stay with it: a new text of
/// the server must not send the refresh token elsewhere.
pub type Grant {
  Grant(
    access: String,
    refresh: Option(String),
    token_endpoint: String,
    client_id: String,
  )
}

type Ask =
  fn(String, List(#(String, String))) -> Result(String, ports.ProviderError)

/// A grant, and for how many seconds it holds if the provider says so.
pub fn exchange(
  ask: Ask,
  attempt: Attempt,
  sign_in: SignIn,
  url: String,
  redirect_uri: String,
  code: String,
) -> Result(#(Grant, Option(Int)), ports.ProviderError) {
  let catalog.SignIn(token_endpoint:, client_id:, ..) = sign_in
  Grant(access: "", refresh: None, token_endpoint:, client_id:)
  |> granted(ask, _, url, [
    #("grant_type", "authorization_code"),
    #("code", code),
    #("redirect_uri", redirect_uri),
    #("code_verifier", verifier(attempt)),
  ])
}

/// The next grant. The refresh token is used up with it.
pub fn renew(
  ask: Ask,
  grant: Grant,
  refresh: String,
  url: String,
) -> Result(#(Grant, Option(Int)), ports.ProviderError) {
  granted(ask, grant, url, [
    #("grant_type", "refresh_token"),
    #("refresh_token", refresh),
  ])
}

fn granted(
  ask: Ask,
  grant: Grant,
  url: String,
  fields: List(#(String, String)),
) -> Result(#(Grant, Option(Int)), ports.ProviderError) {
  let client = [#("client_id", grant.client_id), #("resource", url)]
  use body <- result.try(ask(grant.token_endpoint, list.append(fields, client)))
  use #(access, refresh, seconds) <- result.try(
    json.parse(body, answer_decoder())
    |> result.replace_error(ports.ProviderBroken("no bearer token")),
  )
  use <- bool.guard(
    !vault.valid_value(access),
    Error(ports.ProviderBroken("a token that fits no header")),
  )
  // A provider that sends no new refresh token lets the old one be used again.
  let refresh = option.or(refresh, grant.refresh)
  Ok(#(Grant(..grant, access:, refresh:), seconds))
}

fn answer_decoder() -> Decoder(#(String, Option(String), Option(Int))) {
  use access <- decode.field("access_token", decode.string)
  use kind <- decode.field("token_type", decode.string)
  use refresh <- maybe("refresh_token", decode.string)
  use seconds <- maybe("expires_in", decode.int)
  case string.lowercase(kind) {
    "bearer" -> decode.success(#(access, refresh, seconds))
    _ -> decode.failure(#(access, refresh, seconds), "a bearer token")
  }
}

fn maybe(
  name: String,
  decoder: Decoder(value),
  next: fn(Option(value)) -> Decoder(whole),
) -> Decoder(whole) {
  decode.optional_field(name, None, decode.optional(decoder), next)
}

/// For the vault.
pub fn grant_to_text(grant: Grant) -> String {
  let Grant(access:, refresh:, token_endpoint:, client_id:) = grant
  json.object([
    #("access", json.string(access)),
    #("refresh", json.nullable(refresh, json.string)),
    #("token_endpoint", json.string(token_endpoint)),
    #("client_id", json.string(client_id)),
  ])
  |> json.to_string
}

pub fn grant_from_text(text: String) -> Result(Grant, Nil) {
  json.parse(text, {
    use access <- decode.field("access", decode.string)
    use refresh <- decode.field("refresh", decode.optional(decode.string))
    use token_endpoint <- decode.field("token_endpoint", decode.string)
    use client_id <- decode.field("client_id", decode.string)
    decode.success(Grant(access:, refresh:, token_endpoint:, client_id:))
  })
  |> result.replace_error(Nil)
}

/// The provider gives the grant only to the one who knows it (PKCE).
fn verifier(attempt: Attempt) -> String {
  value_for(attempt, ["verifier"])
}

fn value_for(attempt: Attempt, use_for: List(String)) -> String {
  crypto.hmac(<<string.join(use_for, "\n"):utf8>>, crypto.Sha256, <<
    attempt.secret:utf8,
  >>)
  |> encode
}

fn encode(bytes: BitArray) -> String {
  bit_array.base64_url_encode(bytes, False)
}
