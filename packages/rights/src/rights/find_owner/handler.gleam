//// Slice: whose conversation a session is.

import gleam/result
import pog.{type Connection} as _
import rights/domain
import rights/find_owner/postgres
import rights/ports

/// The person who started the conversation. It checks nobody's right to ask.
pub fn handle(
  database: Connection,
  session_id: String,
) -> Result(String, ports.StoreError) {
  use _ <- result.try(
    domain.check_session(session_id, "session_id")
    |> result.map_error(ports.Refused),
  )
  postgres.find(database, session_id)
}

/// The session and the person of a session that nobody started here. The scopes
/// are those that `list_scopes` would answer for `Use`.
pub fn right(
  database: Connection,
  session_id: String,
  otherwise: String,
) -> Result(#(ports.SessionRight, List(domain.Scope)), ports.StoreError) {
  use _ <- result.try(
    domain.check_session(session_id, "session_id")
    |> result.try(fn(_) { domain.check_person(otherwise, "person") })
    |> result.map_error(ports.Refused),
  )
  use right <- result.map(postgres.find_right(database, session_id, otherwise))
  #(right, domain.scopes(right.person, right.held, domain.Use))
}
