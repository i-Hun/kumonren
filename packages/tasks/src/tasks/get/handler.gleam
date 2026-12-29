//// Slice: read one task of a board.

import gleam/result
import tasks/checks
import tasks/domain
import tasks/ports

/// A task of another board is `UnknownTask`.
pub fn handle(
  store: ports.Store,
  board_id: String,
  task_id: String,
) -> Result(domain.Task, ports.StoreError) {
  use _ <- result.try(
    checks.check_task(board_id, task_id) |> result.map_error(ports.Refused),
  )
  store.get(board_id, task_id)
}
