//// The second public file of the approvals module, because `approvals` is
//// full: the erasure of cards.

import approvals/erase/sql
import gleam/result
import pog
import storage

/// Deletes the cards of these turns and the results of the calls they allowed.
pub fn erase(
  transaction: pog.Connection,
  turn_ids: List(String),
) -> Result(Nil, storage.Failure) {
  sql.erase_requests(transaction, turn_ids)
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}
