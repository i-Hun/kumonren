//// A skill's name can be reused; a guarded move stays with the resource seen.

import gleam/bool
import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import registry

/// Compare the expected identity with the resource held for the caller's move.
pub fn check(
  transaction: pog.Connection,
  record: registry.Record,
  resource: Option(String),
) -> Result(Nil, registry.Refusal) {
  case resource {
    None -> Ok(Nil)
    Some(expected) -> {
      let scopes = [record.scope]
      use _ <- result.try(registry.locked_history(transaction, scopes, record))
      use found <- result.try(registry.resource_id(transaction, scopes, record))
      use <- bool.guard(
        int.to_string(found) != expected,
        Error(registry.LabelMoved),
      )
      Ok(Nil)
    }
  }
}
