//// Slice: whose conversation a session is.

import gleam/option.{type Option}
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

/// The scope of the team of a session, none for a personal one.
pub fn team(
  store: ports.Store,
  session_id: String,
) -> Result(Option(String), ports.StoreError) {
  use _ <- result.try(
    domain.check_session(session_id, "session_id")
    |> result.map_error(ports.Refused),
  )
  store.find_team(session_id)
}
