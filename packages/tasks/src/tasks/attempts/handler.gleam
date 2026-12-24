//// Slice: read the attempts of one task.

import gleam/result
import tasks/checks
import tasks/domain
import tasks/ports

pub fn handle(
  store: ports.Store,
  board_id: String,
  task_id: String,
) -> Result(List(domain.Attempted), ports.StoreError) {
  use _ <- result.try(
    checks.check_task(board_id, task_id) |> result.map_error(ports.Refused),
  )
  store.attempts(board_id, task_id)
}
