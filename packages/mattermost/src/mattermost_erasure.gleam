//// The second public file of the mattermost module, because `mattermost` is
//// full: the erasure of the texts that a chat delivered. What the
//// chat server itself holds is not touched.

import gleam/result
import mattermost/erase/sql
import pog
import storage

/// The posts that became messages of these conversations.
pub fn of_sessions(
  transaction: pog.Connection,
  session_ids: List(String),
) -> Result(Nil, storage.Failure) {
  sql.erase_delivered_of_sessions(transaction, session_ids)
  |> result.try(fn(_) {
    sql.erase_threads_of_sessions(transaction, session_ids)
  })
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}

/// What came from the chat account of this person, and its number on WhatsApp.
pub fn of_person(
  transaction: pog.Connection,
  person_id: String,
) -> Result(Nil, storage.Failure) {
  sql.erase_delivered_of_person(transaction, person_id)
  |> result.try(fn(_) { sql.erase_whatsapp_of_person(transaction, person_id) })
  |> result.try(fn(_) { sql.erase_destination_author(transaction, person_id) })
  |> result.try(fn(_) { sql.erase_threads_of_person(transaction, person_id) })
  |> result.try(fn(_) {
    sql.erase_telegram_recent_of_person(transaction, person_id)
  })
  |> result.try(fn(_) {
    sql.erase_pushed_mentions_of_person(transaction, person_id)
  })
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}
