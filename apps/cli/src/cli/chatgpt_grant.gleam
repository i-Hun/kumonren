//// The rules of "Sign in with ChatGPT" for an open-source app on the computer
//// of one person: the addresses, the requests, and what has to hold
//// before an answer is believed. Pure.

import ffi
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json
import gleam/list
import gleam/result
import gleam/string
import gleam/uri

pub type Provider {
  Provider(
    issuer: String,
    authorize: String,
    token: String,
    revoke: String,
    keys: String,
    /// The loopback port of the callback.
    port: Int,
  )
}

pub fn openai() -> Provider {
  let issuer = "https://auth.openai.com"
  Provider(
    issuer:,
    authorize: issuer <> "/api/accounts/authorize",
    token: issuer <> "/api/accounts/oauth/token",
    revoke: issuer <> "/api/accounts/oauth/revoke",
    keys: issuer <> "/.well-known/jwks.json",
    port: 1455,
  )
}

pub const callback_path = "/auth/callback"

/// Whose plan may be used, and only with this scope.
const plan_scope = "chatgpt.tokens.use.direct"

const scopes =
  "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"

const resource = "https://api.openai.com/v1"

/// The client id of the first sign-in, which registers this installation.
const registration = "dynamic_agent_client"

/// Seconds by which the clocks of the two sides may differ.
const clock_skew_s = 60

/// What is kept between runs. `""` is a value not known yet.
pub type Kept {
  Kept(
    host_id: String,
    client_id: String,
    subject: String,
    email: String,
    id_token: String,
    refresh_token: String,
  )
}

/// The secrets of one attempt to sign in.
pub type Attempt {
  Attempt(state: String, nonce: String, verifier: String)
}

pub type Tokens {
  Tokens(
    access_token: String,
    refresh_token: String,
    id_token: String,
    scope: String,
    expires_in: Int,
  )
}

pub type Refusal {
  /// The person said no, or the provider did.
  Denied(code: String)
  /// The answer does not belong to this attempt or fails a check.
  Untrusted(what: String)
  NoPlanScope
}

/// A random UUID of version 4, as a URN.
pub fn new_host_id() -> String {
  let random =
    crypto.strong_random_bytes(16)
    |> bit_array.base16_encode
    |> string.lowercase
  let part = fn(from, length) { string.slice(random, from, length) }
  "urn:uuid:"
  <> part(0, 8)
  <> "-"
  <> part(8, 4)
  <> "-4"
  <> part(13, 3)
  <> "-8"
  <> part(17, 3)
  <> "-"
  <> part(20, 12)
}

pub fn new_attempt() -> Attempt {
  let random = fn() {
    bit_array.base64_url_encode(crypto.strong_random_bytes(32), False)
  }
  Attempt(state: random(), nonce: random(), verifier: random())
}

fn redirect(provider: Provider) -> String {
  "http://127.0.0.1:" <> int.to_string(provider.port) <> callback_path
}

pub fn authorize_url(
  provider: Provider,
  kept: Kept,
  attempt: Attempt,
) -> String {
  let challenge =
    crypto.hash(crypto.Sha256, bit_array.from_string(attempt.verifier))
    |> bit_array.base64_url_encode(False)
  let client = case kept.client_id {
    "" -> [#("client_id", registration), #("agent_name_hint", "Kumonren")]
    id -> [#("client_id", id)]
  }
  let hint = case kept.id_token {
    "" -> []
    token -> [#("id_token_hint", token)]
  }
  let query =
    list.flatten([
      client,
      hint,
      [
        #("ext_agent_host_id", kept.host_id),
        #("response_type", "code"),
        #("redirect_uri", redirect(provider)),
        #("scope", scopes),
        #("resource", resource),
        #("state", attempt.state),
        #("nonce", attempt.nonce),
        #("code_challenge", challenge),
        #("code_challenge_method", "S256"),
      ],
    ])
  provider.authorize <> "?" <> uri.query_to_string(query)
}

/// The code and the client id of the callback. A first sign-in brings the id
/// under which the installation was registered; a later one keeps its own.
pub fn callback(
  query: String,
  kept: Kept,
  attempt: Attempt,
) -> Result(#(String, String), Refusal) {
  let fields = uri.parse_query(query) |> result.unwrap([])
  let field = fn(name) { list.key_find(fields, name) |> result.unwrap("") }
  use <- bool.guard(field("state") != attempt.state, Error(Untrusted("state")))
  use <- bool.guard(field("error") != "", Error(Denied(field("error"))))
  let code = field("code")
  use <- bool.guard(code == "", Error(Untrusted("code")))
  case kept.client_id, field("client_id") {
    "", "" -> Error(Untrusted("client_id"))
    "", id if id == registration -> Error(Untrusted("client_id"))
    "", id -> Ok(#(code, id))
    own, "" -> Ok(#(code, own))
    own, id if id == own -> Ok(#(code, own))
    _, _ -> Error(Untrusted("client_id"))
  }
}

pub fn exchange_form(
  provider: Provider,
  client_id: String,
  code: String,
  attempt: Attempt,
) -> String {
  uri.query_to_string([
    #("grant_type", "authorization_code"),
    #("client_id", client_id),
    #("code", code),
    #("code_verifier", attempt.verifier),
    #("redirect_uri", redirect(provider)),
    #("resource", resource),
  ])
}

pub fn refresh_form(kept: Kept) -> String {
  uri.query_to_string([
    #("grant_type", "refresh_token"),
    #("client_id", kept.client_id),
    #("refresh_token", kept.refresh_token),
    #("resource", resource),
  ])
}

pub fn revoke_form(kept: Kept) -> String {
  uri.query_to_string([
    #("client_id", kept.client_id),
    #("token", kept.refresh_token),
    #("token_type_hint", "refresh_token"),
  ])
}

/// `kept` with the refresh token of an answer that has one, whatever else holds
/// of it: the provider takes the old one no more.
pub fn rotated(kept: Kept, body: String) -> Kept {
  let decoder = decode.at(["refresh_token"], decode.string)
  case json.parse(body, decoder) {
    Ok(refresh_token) if refresh_token != "" -> Kept(..kept, refresh_token:)
    Ok(_) | Error(_) -> kept
  }
}

/// The answer of the token endpoint. `before` fills what a renewal leaves out.
pub fn tokens(
  body: String,
  before_id_token: String,
) -> Result(Tokens, Refusal) {
  let decoder = {
    use access_token <- decode.field("access_token", decode.string)
    use refresh_token <- decode.field("refresh_token", decode.string)
    use expires_in <- decode.field("expires_in", decode.int)
    use id_token <- decode.optional_field(
      "id_token",
      before_id_token,
      decode.string,
    )
    use scope <- decode.optional_field("scope", "", decode.string)
    decode.success(Tokens(
      access_token:,
      refresh_token:,
      id_token:,
      scope:,
      expires_in:,
    ))
  }
  json.parse(body, decoder) |> result.replace_error(Untrusted("token_answer"))
}

/// A renewal may leave the scope out, which keeps what was granted.
pub fn granted(scope: String, renewal renewal: Bool) -> Result(Nil, Refusal) {
  case list.contains(string.split(scope, " "), plan_scope) {
    True -> Ok(Nil)
    False ->
      case renewal && scope == "" {
        True -> Ok(Nil)
        False -> Error(NoPlanScope)
      }
  }
}

type Claims {
  Claims(
    issuer: String,
    audience: List(String),
    expires: Int,
    nonce: String,
    subject: String,
    email: String,
  )
}

type Key {
  Key(id: String, modulus: String, exponent: String)
}

/// Whose ID token this is, after its signature, issuer, audience, time and
/// nonce held. Gives the subject and the email.
pub fn identity(
  token: String,
  keys: String,
  provider: Provider,
  client_id: String,
  nonce: String,
  now_s now_s: Int,
) -> Result(#(String, String), Refusal) {
  let untrusted = Untrusted("id_token")
  use #(header, payload, signature) <- result.try(
    case string.split(token, ".") {
      [header, payload, signature] -> Ok(#(header, payload, signature))
      _ -> Error(untrusted)
    },
  )
  let header_decoder = {
    use algorithm <- decode.field("alg", decode.string)
    use id <- decode.field("kid", decode.string)
    decode.success(#(algorithm, id))
  }
  use #(algorithm, id) <- result.try(part(header, header_decoder))
  use <- bool.guard(algorithm != "RS256", Error(untrusted))
  let keys_decoder =
    decode.field(
      "keys",
      decode.list(
        decode.one_of(key_decoder(), [decode.success(Key("", "", ""))]),
      ),
      decode.success,
    )
  use key <- result.try(
    json.parse(keys, keys_decoder)
    |> result.try_recover(fn(_) { Ok([]) })
    |> result.try(list.find(_, fn(key: Key) { key.id == id }))
    |> result.replace_error(untrusted),
  )
  let decoded = {
    use signature <- result.try(bit_array.base64_url_decode(signature))
    use modulus <- result.try(bit_array.base64_url_decode(key.modulus))
    use exponent <- result.map(bit_array.base64_url_decode(key.exponent))
    ffi.rsa_verify_sha256(
      bit_array.from_string(header <> "." <> payload),
      signature,
      modulus,
      exponent,
    )
  }
  use <- bool.guard(decoded != Ok(True), Error(untrusted))
  use claims <- result.try(part(payload, claims_decoder()))
  let holds =
    claims.issuer == provider.issuer
    && list.contains(claims.audience, client_id)
    && claims.expires + clock_skew_s > now_s
    && claims.nonce == nonce
    && claims.subject != ""
  case holds {
    True -> Ok(#(claims.subject, claims.email))
    False -> Error(untrusted)
  }
}

fn part(encoded: String, decoder: Decoder(a)) -> Result(a, Refusal) {
  bit_array.base64_url_decode(encoded)
  |> result.try(bit_array.to_string)
  |> result.try(fn(text) {
    json.parse(text, decoder) |> result.replace_error(Nil)
  })
  |> result.replace_error(Untrusted("id_token"))
}

fn key_decoder() -> Decoder(Key) {
  use id <- decode.field("kid", decode.string)
  use modulus <- decode.field("n", decode.string)
  use exponent <- decode.field("e", decode.string)
  decode.success(Key(id:, modulus:, exponent:))
}

fn claims_decoder() -> Decoder(Claims) {
  use issuer <- decode.field("iss", decode.string)
  use audience <- decode.field(
    "aud",
    decode.one_of(decode.list(decode.string), [
      decode.map(decode.string, fn(one) { [one] }),
    ]),
  )
  use expires <- decode.field("exp", decode.int)
  use nonce <- decode.optional_field("nonce", "", decode.string)
  use subject <- decode.field("sub", decode.string)
  use email <- decode.optional_field("email", "", decode.string)
  decode.success(Claims(issuer:, audience:, expires:, nonce:, subject:, email:))
}

pub fn encode(kept: Kept) -> String {
  json.object([
    #("host_id", json.string(kept.host_id)),
    #("client_id", json.string(kept.client_id)),
    #("subject", json.string(kept.subject)),
    #("email", json.string(kept.email)),
    #("id_token", json.string(kept.id_token)),
    #("refresh_token", json.string(kept.refresh_token)),
  ])
  |> json.to_string
}

pub fn decode(text: String) -> Result(Kept, json.DecodeError) {
  let decoder = {
    use host_id <- decode.field("host_id", decode.string)
    use client_id <- decode.field("client_id", decode.string)
    use subject <- decode.field("subject", decode.string)
    use email <- decode.field("email", decode.string)
    use id_token <- decode.field("id_token", decode.string)
    use refresh_token <- decode.field("refresh_token", decode.string)
    decode.success(Kept(
      host_id:,
      client_id:,
      subject:,
      email:,
      id_token:,
      refresh_token:,
    ))
  }
  json.parse(text, decoder)
}
