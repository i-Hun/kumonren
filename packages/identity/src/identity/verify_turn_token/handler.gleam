//// Slice: verify a turn token against the turn a request is about.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/result
import gleam/string
import identity/domain
import identity/payload

pub type Refusal {
  Forged
  Expired
  OtherTurn
}

/// Longer tokens are refused before any crypto, so a caller cannot spend
/// work on an arbitrary string.
pub const token_limit = 8192

pub fn handle(
  key: domain.Key,
  now: Int,
  token: String,
  turn_id: String,
) -> Result(domain.Grant, Refusal) {
  use <- bool.guard(string.code_unit_size(token) > token_limit, Error(Forged))
  use message <- result.try(
    crypto.verify_signed_message(token, secret_bits(key))
    |> result.replace_error(Forged),
  )
  use <- bool.guard(!has_sha256_header(token), Error(Forged))
  use text <- result.try(
    bit_array.to_string(message) |> result.replace_error(Forged),
  )
  use decoded <- result.try(
    payload.decode(text) |> result.replace_error(Forged),
  )
  use grant <- result.try(
    domain.validate(decoded.grant) |> result.replace_error(Forged),
  )
  use <- bool.guard(decoded.expires_at <= now, Error(Expired))
  use <- bool.guard(grant.turn_id != turn_id, Error(OtherTurn))
  Ok(grant)
}

/// `verify_signed_message` reads the algorithm from the token, so the header
/// must also be exactly the one that Sha256 signing gives.
fn has_sha256_header(token: String) -> Bool {
  case string.split(token, on: ".") {
    [header, _, _] ->
      bit_array.base64_url_decode(header)
      |> result.map(fn(bits) { bits == <<"HS256":utf8>> })
      |> result.unwrap(False)
    _ -> False
  }
}

fn secret_bits(key: domain.Key) -> BitArray {
  bit_array.from_string(domain.secret(key))
}
