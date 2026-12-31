//// An internal share follows each reservation bought for a conversation loop.

import gleam/result
import pog
import storage
import usage/read_loop_spend/sql

pub fn account(trigger_id: String) -> String {
  "loop/" <> trigger_id
}

/// Counts the actual charges and the maximum in each outstanding reservation.
pub fn used(
  database: pog.Connection,
  trigger_id: String,
) -> Result(Int, storage.Failure) {
  use found <- result.try(
    sql.used(database, account(trigger_id)) |> result.map_error(storage.failure),
  )
  case found.rows {
    [row] -> Ok(row.used_micro)
    _ -> Error(storage.Defect("expected one loop usage total"))
  }
}
