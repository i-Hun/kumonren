//// The second public file of the skill_hub module, because `skill_hub` is
//// full: the erasure of what one scope proposed, shared and imported

import gleam/list
import gleam/result
import pog
import skill_hub/erase/sql
import storage

/// Returns the digests of the proposed texts that went.
pub fn scope(
  transaction: pog.Connection,
  scope scope: String,
) -> Result(List(String), storage.Failure) {
  sql.erase_records(transaction, scope)
  |> result.map(fn(found) { list.map(found.rows, fn(row) { row.sha256 }) })
  |> result.map_error(storage.failure)
}

/// Deletes the cards of texts that no skill has any more.
pub fn cards(
  transaction: pog.Connection,
  digests: List(String),
) -> Result(Nil, storage.Failure) {
  sql.erase_cards(transaction, digests)
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}
