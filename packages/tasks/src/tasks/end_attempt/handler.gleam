//// Slice: the worker finishes, blocks or releases its task.

import gleam/option.{type Option}
import gleam/result
import pog.{type Connection} as _
import tasks/checks
import tasks/domain
import tasks/end_attempt/postgres
import tasks/failure
import tasks/persistence
import tasks/submission

/// Only the attempt that holds the task may end it. The same end again is no
/// error.
pub fn handle(
  database: Connection,
  journal: persistence.Journal,
  tell: persistence.Tell,
  attempt: domain.Attempt,
  ending: domain.Ending,
  submission: Option(submission.Submission),
) -> Result(domain.Step, failure.Error) {
  let checked = {
    use _ <- result.try(checks.check_attempt(attempt))
    use _ <- result.try(checks.check_ending(ending))
    checks.check_result(option.map(submission, fn(value) { value.result }))
  }
  use _ <- result.try(result.map_error(checked, failure.Refused))
  postgres.end_attempt(database, journal, tell, attempt, ending, submission)
}
