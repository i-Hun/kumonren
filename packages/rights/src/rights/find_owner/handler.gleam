//// Slice: whose conversation a session is.

import gleam/result
import rights/domain
import rights/ports

/// The person who started the conversation. It checks nobody's right to ask.
pub fn handle(
  store: ports.Store,
  session_id: String,
) -> Result(String, ports.StoreError) {
  use _ <- result.try(
    domain.check_session(session_id, "session_id")
    |> result.map_error(ports.Refused),
  )
  store.find_owner(session_id)
}

/// The session and the person of a session that nobody started here. The scopes
/// are those that `list_scopes` would answer for `Use`.
pub fn right(
  store: ports.Store,
  session_id: String,
  otherwise: String,
) -> Result(#(ports.SessionRight, List(domain.Scope)), ports.StoreError) {
  use _ <- result.try(
    domain.check_session(session_id, "session_id")
    |> result.try(fn(_) { domain.check_person(otherwise, "person") })
    |> result.map_error(ports.Refused),
  )
  use right <- result.map(store.find_right(session_id, otherwise))
  #(right, domain.scopes(right.person, right.held, domain.Use))
}
