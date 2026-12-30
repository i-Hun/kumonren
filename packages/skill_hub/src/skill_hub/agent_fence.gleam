//// Shared publication lock for access changes and agent lifecycle decisions.

import gleam/result
import pog
import skill_hub/sql
import storage

pub fn lock(
  transaction: pog.Connection,
  scope: String,
  name: String,
) -> Result(Nil, storage.Failure) {
  sql.lock_agent(transaction, scope, name)
  |> result.map_error(storage.failure)
  |> result.replace(Nil)
}
