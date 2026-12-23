//// Slice: find the tasks that wait for one task.

import gleam/result
import tasks/domain
import tasks/ports

pub fn handle(
  store: ports.Store,
  board_id: String,
  task_id: String,
) -> Result(List(String), ports.StoreError) {
  use _ <- result.try(
    domain.check_task(board_id, task_id) |> result.map_error(ports.Refused),
  )
  store.waiting_for(board_id, task_id)
}
