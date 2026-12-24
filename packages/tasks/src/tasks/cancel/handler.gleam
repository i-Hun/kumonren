//// Slice: the owner gives a task up.

import gleam/result
import tasks/checks
import tasks/domain
import tasks/ports

pub fn handle(
  store: ports.Store,
  board_id: String,
  task_id: String,
) -> Result(domain.Step, ports.StoreError) {
  use _ <- result.try(
    checks.check_task(board_id, task_id) |> result.map_error(ports.Refused),
  )
  store.cancel(board_id, task_id)
}
