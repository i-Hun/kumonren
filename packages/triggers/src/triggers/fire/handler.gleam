//// Slice: turn each due trigger into one run and set its next start, in one
//// transaction. After a time without a hub a trigger runs once, not once for
//// every time that was missed.

import gleam/list
import gleam/option.{None}
import gleam/result
import pog.{type Connection} as _
import triggers/fire/postgres
import triggers/starts.{type Calendar}

/// Returns how many runs were added.
pub fn handle(
  transaction: Connection,
  calendar: Calendar(postgres.Failure),
  now now: Int,
) -> Result(Int, postgres.Failure) {
  use due <- result.try(postgres.take(transaction, now))
  use _ <- result.map(
    list.try_each(due, fn(due) {
      use Nil <- result.try(postgres.add_run(transaction, due.id, due.start))
      use next <- result.try(case starts.after_run(calendar, due.plan, now) {
        Ok(next) -> Ok(next)
        Error(starts.ClockFailed(failure)) -> Error(failure)
        // Nothing left that the expression or the zone would give.
        Error(starts.Refused(_)) -> Ok(None)
      })
      postgres.move_on(transaction, due.id, next)
    }),
  )
  list.length(due)
}
