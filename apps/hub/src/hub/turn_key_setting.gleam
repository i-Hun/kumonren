//// The settings of the key that signs the token of a turn.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/company
import identity

/// A holder of a bearer token must not be able to sign turn tokens, so none of
/// `bearers` may be a turn key. Returns all these secrets too: no later one may
/// repeat them.
pub fn read(
  get: fn(String) -> Option(String),
  bearers: List(String),
) -> Result(#(identity.SigningKey, List(String)), company.Problem) {
  let name = "KUMONREN_TURN_KEY"
  use secret <- result.try(get(name) |> option.to_result(company.Missing(name)))
  let invalid = company.Invalid(name)
  use <- bool.guard(list.contains(bearers, secret), Error(invalid))
  use key <- result.try(
    identity.signing_key(secret) |> result.replace_error(invalid),
  )
  let secrets = [secret, ..bearers]
  let name = "KUMONREN_TURN_KEY_OTHER"
  case get(name) {
    None | Some("") -> Ok(#(key, secrets))
    Some(other) -> {
      let invalid = company.Invalid(name)
      use <- bool.guard(list.contains(secrets, other), Error(invalid))
      identity.accept_other(key, other)
      |> result.map(fn(key) { #(key, [other, ..secrets]) })
      |> result.replace_error(invalid)
    }
  }
}
