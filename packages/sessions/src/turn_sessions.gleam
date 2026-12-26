//// Public entry for the sessions of many turns at once, for a report.
//// `sessions` is the entry for one conversation.

import gleam/dict.{type Dict}
import gleam/result
import pog
import sessions/turn_sessions/postgres
import storage

/// The session id by turn id, one query for all. A turn that no session has is
/// not in it.
pub fn read(
  db: pog.Connection,
  turn_ids: List(String),
) -> Result(Dict(String, String), storage.Failure) {
  postgres.sessions_of(db, turn_ids) |> result.map(dict.from_list)
}
