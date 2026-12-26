//// The second public file of the mattermost module, because `mattermost` is
//// full: the erasure of the texts that a chat delivered (ADR-0103). What the
//// chat server itself holds is not touched.

import gleam/result
import mattermost/erase/sql
import pog
import storage

/// The posts that became messages of these conversations.
pub fn of_sessions(
  tx: pog.Connection,
  session_ids: List(String),
) -> Result(Nil, storage.Failure) {
  sql.erase_delivered_of_sessions(tx, session_ids)
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}

/// What came from the chat account of this person, and its number on WhatsApp.
pub fn of_person(
  tx: pog.Connection,
  person_id: String,
) -> Result(Nil, storage.Failure) {
  sql.erase_delivered_of_person(tx, person_id)
  |> result.try(fn(_) { sql.erase_whatsapp_of_person(tx, person_id) })
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}
