//// Slice: say who a task is for, before it starts.

import gleam/result
import tasks/checks
import tasks/domain
import tasks/ports

/// The same values again are no error, whatever the task does now.
pub fn handle(
  store: ports.Store,
  assignment: domain.Assignment,
) -> Result(domain.Step, ports.StoreError) {
  use _ <- result.try(
    checks.check_assignment(assignment) |> result.map_error(ports.Refused),
  )
  store.assign(assignment)
}
