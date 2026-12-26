//// The token with which the Bot Connector of Microsoft signs what it sends to
//// a bot, and what must hold of it (ADR-0099). Pure but for the signature.

import ffi
import gleam/bit_array
import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

/// Who signs what the Bot Connector sends.
const issuer = "https://api.botframework.com"

/// How far the clocks may differ.
const skew_seconds = 300

/// A token as it came, not checked yet.
pub type Token {
  Token(key_id: String, claims: Claims, signed: BitArray, signature: BitArray)
}

pub type Claims {
  Claims(
    issuer: String,
    audience: String,
    expires: Int,
    not_before: Option(Int),
    service_url: String,
  )
}

/// A key that Microsoft publishes. `endorsements` are the channels for which it
/// may sign.
pub type Key {
  Key(
    id: String,
    modulus: BitArray,
    exponent: BitArray,
    endorsements: List(String),
  )
}

/// The header holds no token that can be checked.
pub type NotAToken {
  NotAToken
}

/// Reads the value of the `authorization` header.
pub fn read(header: String) -> Result(Token, NotAToken) {
  use token <- result.try(case header {
    "Bearer " <> token -> Ok(token)
    _ -> Error(NotAToken)
  })
  case string.split(token, ".") {
    [header, claims, signature] -> {
      use head <- result.try(part(header, head_decoder()))
      use found <- result.try(part(claims, claims_decoder()))
      use signature <- result.try(
        bit_array.base64_url_decode(signature)
        |> result.replace_error(NotAToken),
      )
      let #(algorithm, key_id) = head
      // No other algorithm, so that the token cannot choose a weaker one.
      use <- bool.guard(algorithm != "RS256", Error(NotAToken))
      let signed = bit_array.from_string(header <> "." <> claims)
      Ok(Token(key_id:, claims: found, signed:, signature:))
    }
    _ -> Error(NotAToken)
  }
}

/// Whether the claims are those of a call of Teams to this application, now,
/// about the activity that names this address.
pub fn meant_for(
  claims: Claims,
  app_id app_id: String,
  service_url service_url: String,
  now_seconds now: Int,
) -> Bool {
  claims.issuer == issuer
  && claims.audience == app_id
  && claims.expires > now - skew_seconds
  && case claims.not_before {
    Some(from) -> from <= now + skew_seconds
    None -> True
  }
  && claims.service_url == service_url
}

pub fn signed_by(token: Token, key: Key) -> Bool {
  ffi.rsa_verify_sha256(
    token.signed,
    token.signature,
    // The modulus and the exponent, in this order.
    key.modulus,
    key.exponent,
  )
}

/// The RSA keys of a set of JSON Web Keys. A key of another kind is left out.
pub fn keys(body: String) -> Result(List(Key), json.DecodeError) {
  let one = {
    use kind <- decode.field("kty", decode.string)
    use id <- decode.optional_field("kid", "", decode.string)
    use modulus <- decode.optional_field("n", "", decode.string)
    use exponent <- decode.optional_field("e", "", decode.string)
    use endorsements <- decode.optional_field(
      "endorsements",
      [],
      decode.list(decode.string),
    )
    decode.success(#(kind, id, modulus, exponent, endorsements))
  }
  use found <- result.map(json.parse(
    body,
    decode.at(["keys"], decode.list(one)),
  ))
  use #(kind, id, modulus, exponent, endorsements) <- list.flat_map(found)
  case
    kind,
    bit_array.base64_url_decode(modulus),
    bit_array.base64_url_decode(exponent)
  {
    "RSA", Ok(modulus), Ok(exponent) if id != "" -> [
      Key(id:, modulus:, exponent:, endorsements:),
    ]
    _, _, _ -> []
  }
}

fn part(text: String, decoder: Decoder(a)) -> Result(a, NotAToken) {
  use bytes <- result.try(
    bit_array.base64_url_decode(text) |> result.replace_error(NotAToken),
  )
  json.parse_bits(bytes, decoder) |> result.replace_error(NotAToken)
}

fn head_decoder() -> Decoder(#(String, String)) {
  use algorithm <- decode.field("alg", decode.string)
  use key_id <- decode.field("kid", decode.string)
  decode.success(#(algorithm, key_id))
}

fn claims_decoder() -> Decoder(Claims) {
  use issuer <- decode.field("iss", decode.string)
  use audience <- decode.field("aud", decode.string)
  use expires <- decode.field("exp", decode.int)
  use not_before <- decode.optional_field(
    "nbf",
    None,
    decode.map(decode.int, Some),
  )
  use service_url <- decode.field("serviceurl", decode.string)
  decode.success(Claims(issuer:, audience:, expires:, not_before:, service_url:))
}
