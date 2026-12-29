import delegation/sql
import gleam/result
import pog
import storage

/// Only one answer can be published, and only before the original deadline.
pub fn answered(
  transaction: pog.Connection,
  turn_id: String,
  id: String,
  digest: String,
) -> Result(Bool, storage.Failure) {
  use changed <- result.map(
    sql.answer_consultation(transaction, turn_id, id, digest)
    |> result.map_error(storage.failure),
  )
  changed.count == 1
}

/// End pending calls while the caller holds the target's quarantine lock.
pub fn expire(
  transaction: pog.Connection,
  target: String,
) -> Result(Int, storage.Failure) {
  use changed <- result.map(
    sql.expire_consultations(transaction, target)
    |> result.map_error(storage.failure),
  )
  changed.count
}

/// Offline replay distinguishes a tool's paid request from the parent's.
pub fn consulted(
  database: pog.Connection,
  turn_id: String,
  id: String,
) -> Result(Bool, storage.Failure) {
  use found <- result.map(
    sql.read_consultation(database, turn_id, id)
    |> result.map_error(storage.failure),
  )
  found.count == 1
}
