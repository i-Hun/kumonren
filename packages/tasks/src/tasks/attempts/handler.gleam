//// Slice: read the attempts of one task.

import gleam/result
import tasks/attempted
import tasks/checks
import tasks/ports

/// A task that nobody has claimed has no attempts; one that does not exist is
/// `UnknownTask`.
pub fn handle(
  store: ports.Store,
  board_id: String,
  task_id: String,
) -> Result(List(attempted.Attempted), ports.StoreError) {
  use _ <- result.try(
    checks.check_task(board_id, task_id) |> result.map_error(ports.Refused),
  )
  store.attempts(board_id, task_id)
}
