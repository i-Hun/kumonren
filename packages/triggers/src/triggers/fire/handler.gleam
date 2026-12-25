//// Slice: turn each due trigger into one run and set its next start, in one
//// transaction. After a time without a hub a trigger runs once, not once for
//// every time that was missed.

import gleam/list
import gleam/option.{type Option, None}
import gleam/result
import triggers/domain.{type Calendar, type Start}

pub type Due {
  Due(id: String, plan: domain.Plan, start: Start)
}

pub type Store(failure) {
  Store(
    /// The triggers that are due at this instant, locked.
    take: fn(Int) -> Result(List(Due), failure),
    add_run: fn(String, Start) -> Result(Nil, failure),
    move_on: fn(String, Option(Start)) -> Result(Nil, failure),
  )
}

/// Returns how many runs were added.
pub fn handle(
  store: Store(failure),
  calendar: Calendar(failure),
  now now: Int,
) -> Result(Int, failure) {
  use due <- result.try(store.take(now))
  use _ <- result.map(
    list.try_each(due, fn(due) {
      use Nil <- result.try(store.add_run(due.id, due.start))
      use next <- result.try(case domain.after_run(calendar, due.plan, now) {
        Ok(next) -> Ok(next)
        Error(domain.ClockFailed(failure)) -> Error(failure)
        // Nothing left that the expression or the zone would give.
        Error(domain.Refused(_)) -> Ok(None)
      })
      store.move_on(due.id, next)
    }),
  )
  list.length(due)
}
