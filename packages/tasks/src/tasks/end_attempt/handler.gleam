//// Slice: the worker finishes, blocks or releases its task.

import gleam/option.{type Option}
import gleam/result
import tasks/checks
import tasks/domain
import tasks/ports

/// Only the attempt that holds the task may end it. The same end again is no
/// error.
pub fn handle(
  store: ports.Store,
  attempt: domain.Attempt,
  ending: domain.Ending,
  submission: Option(ports.Submission),
) -> Result(domain.Step, ports.StoreError) {
  let checked = {
    use _ <- result.try(checks.check_attempt(attempt))
    use _ <- result.try(checks.check_ending(ending))
    checks.check_result(option.map(submission, fn(value) { value.result }))
  }
  use _ <- result.try(result.map_error(checked, ports.Refused))
  store.end_attempt(attempt, ending, submission)
}
