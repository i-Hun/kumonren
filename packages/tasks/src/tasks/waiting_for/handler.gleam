//// Slice: find the tasks that wait for one task.

import gleam/result
import tasks/checks
import tasks/ports

/// Only tasks that have not started, because later a parent holds nobody up.
pub fn handle(
  store: ports.Store,
  board_id: String,
  task_id: String,
) -> Result(List(String), ports.StoreError) {
  use _ <- result.try(
    checks.check_task(board_id, task_id) |> result.map_error(ports.Refused),
  )
  store.waiting_for(board_id, task_id)
}
