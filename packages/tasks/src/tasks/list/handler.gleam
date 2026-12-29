//// Slice: read the tasks of one board.

import gleam/result
import tasks/checks
import tasks/domain
import tasks/ports

/// A board that nobody has used is empty, not an error.
pub fn handle(
  store: ports.Store,
  board_id: String,
  full full: Bool,
) -> Result(List(domain.Task), ports.StoreError) {
  use _ <- result.try(
    checks.check_identifier(board_id, "board_id")
    |> result.map_error(ports.Refused),
  )
  store.list(board_id, full)
}
