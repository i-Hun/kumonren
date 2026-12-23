//// Slice: put a new task on a board.

import gleam/result
import tasks/domain
import tasks/ports

pub fn handle(
  store: ports.Store,
  task: domain.NewTask,
) -> Result(domain.Step, ports.StoreError) {
  use task <- result.try(
    domain.check_new_task(task) |> result.map_error(ports.Refused),
  )
  store.create(task)
}
