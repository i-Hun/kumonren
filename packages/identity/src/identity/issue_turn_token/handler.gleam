//// Slice: issue the short-lived token of one turn.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/result
import identity/domain
import identity/payload

pub type Command {
  Command(grant: domain.Grant, lifetime_seconds: Int)
}

pub type Refusal {
  InvalidGrant(field: String)
  InvalidLifetime
}

pub fn handle(
  key: domain.Key,
  now: Int,
  command: Command,
) -> Result(String, Refusal) {
  use <- bool.guard(
    !domain.valid_lifetime(command.lifetime_seconds),
    Error(InvalidLifetime),
  )
  use grant <- result.try(
    domain.validate(command.grant)
    |> result.map_error(fn(invalid) { refused(invalid) }),
  )
  let expires_at = now + command.lifetime_seconds
  let message = payload.encode(payload.Payload(grant:, expires_at:))
  Ok(sign(key, message))
}

fn refused(invalid: domain.Invalid) -> Refusal {
  case invalid {
    domain.InvalidField(field:) -> InvalidGrant(field)
  }
}

fn sign(key: domain.Key, message: String) -> String {
  crypto.sign_message(
    bit_array.from_string(message),
    bit_array.from_string(domain.secret(key)),
    crypto.Sha256,
  )
}
