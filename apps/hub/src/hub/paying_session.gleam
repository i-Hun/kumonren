//// The conversation whose key pays for a request and ends it. An executor has no
//// key of its own, so while its split is open the one of the lead counts for it
//// (ADR-0080).

import delegation
import gleam/option.{None, Some}
import gleam/result
import pog
import storage

pub fn of(
  db: pog.Connection,
  session_id: String,
) -> Result(String, storage.Failure) {
  use split <- result.map(delegation.of_part(db, session_id))
  case split {
    Some(split) if !split.closed -> split.lead_session_id
    Some(_) | None -> session_id
  }
}
