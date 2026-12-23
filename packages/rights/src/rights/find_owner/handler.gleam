//// Slice: whose conversation a session is.

import gleam/result
import rights/domain
import rights/ports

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
