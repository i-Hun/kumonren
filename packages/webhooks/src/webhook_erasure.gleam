//// The second public file of the webhooks module: what an erasure takes away.
//// A notice holds ids and the name of a conversation.

import gleam/result
import pog
import storage
import webhooks
import webhooks/erase/sql

/// Deletes the notices about these turns.
pub fn turns(
  transaction: pog.Connection,
  turn_ids: List(String),
) -> Result(Nil, storage.Failure) {
  sql.erase_turns(transaction, turn_ids)
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}

/// Deletes the address of a person and every notice to it.
pub fn of_person(
  transaction: pog.Connection,
  person_id: String,
) -> Result(Nil, storage.Failure) {
  let owner = webhooks.person_owner(person_id)
  use _ <- result.try(
    sql.erase_notices(transaction, owner) |> result.map_error(storage.failure),
  )
  sql.erase_address(transaction, owner)
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}
