//// The second public file of the models module, because `models` is full: the
//// erasure of saved answers (ADR-0103).

import gleam/result
import models/erase/sql
import pog
import storage

/// Deletes the saved answers of these requests. A request that is repeated
/// after that is refused by its turn, which is gone.
pub fn erase(
  tx: pog.Connection,
  request_ids: List(String),
) -> Result(Nil, storage.Failure) {
  sql.erase_answers(tx, request_ids)
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}
