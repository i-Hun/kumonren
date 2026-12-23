//// Slice: the worker finishes, blocks or releases its task.

import gleam/result
import tasks/domain
import tasks/ports

pub fn handle(
  store: ports.Store,
  attempt: domain.Attempt,
  ending: domain.Ending,
) -> Result(domain.Step, ports.StoreError) {
  let checked = {
    use _ <- result.try(domain.check_attempt(attempt))
    domain.check_ending(ending)
  }
  use _ <- result.try(result.map_error(checked, ports.Refused))
  store.end_attempt(attempt, ending)
}
