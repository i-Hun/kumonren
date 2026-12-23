//// Slice: issue the short-lived token of one turn.

import gleam/bool
import gleam/result
import identity/domain
import identity/jwt
import identity/payload

pub type Command {
  Command(grant: domain.Grant, lifetime_seconds: Int)
}

pub type Refusal {
  InvalidGrant(field: String)
  InvalidLifetime
  /// The key could not sign. It says nothing about the grant.
  NotSigned
}

pub fn handle(
  key: jwt.Key,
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
  payload.encode(payload.Payload(grant:, expires_at:))
  |> jwt.sign(key, _)
  |> result.replace_error(NotSigned)
}

fn refused(invalid: domain.Invalid) -> Refusal {
  case invalid {
    domain.InvalidField(field:) -> InvalidGrant(field)
  }
}
