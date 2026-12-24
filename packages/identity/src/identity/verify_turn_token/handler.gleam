//// Slice: verify a turn token against the turn a request is about.

import gleam/bool
import gleam/result
import gleam/string
import identity/domain
import identity/jwt
import identity/payload

/// The first check that failed: signature and content, then the time, then the
/// turn.
pub type Refusal {
  Forged
  Expired
  OtherTurn
}

/// Longer tokens are refused before any crypto, so a caller cannot spend
/// work on an arbitrary string.
pub const token_limit = 8192

/// The right that the token carries. Whether the claim still holds the turn is
/// for the database to say.
pub fn handle(
  keys: List(jwt.Key),
  now: Int,
  token: String,
  turn_id: String,
) -> Result(domain.Grant, Refusal) {
  use grant <- result.try(read(keys, now, token))
  use <- bool.guard(grant.turn_id != turn_id, Error(OtherTurn))
  Ok(grant)
}

/// The turn is the one that the token names.
pub fn read(
  keys: List(jwt.Key),
  now: Int,
  token: String,
) -> Result(domain.Grant, Refusal) {
  use <- bool.guard(string.code_unit_size(token) > token_limit, Error(Forged))
  use claims <- result.try(
    jwt.open(token, keys) |> result.replace_error(Forged),
  )
  use decoded <- result.try(
    payload.decode(claims) |> result.replace_error(Forged),
  )
  use grant <- result.try(
    domain.validate(decoded.grant) |> result.replace_error(Forged),
  )
  use <- bool.guard(decoded.expires_at <= now, Error(Expired))
  Ok(grant)
}
