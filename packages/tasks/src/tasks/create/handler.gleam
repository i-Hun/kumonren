//// Slice: put a new task on a board.

import gleam/result
import tasks/checks
import tasks/domain
import tasks/ports

/// The task id is the request key: the same task again is no error.
pub fn handle(
  store: ports.Store,
  task: domain.NewTask,
) -> Result(domain.Step, ports.StoreError) {
  use task <- result.try(
    checks.check_new_task(task) |> result.map_error(ports.Refused),
  )
  store.create(task)
}
