//// Slice: a person makes a trigger.

import gleam/bool
import gleam/option.{type Option}
import gleam/result
import triggers/domain.{type Calendar, type Draft, type Invalid}

/// Writes of one creation, in its transaction.
pub type Store(failure) {
  Store(
    /// Locks the person and counts their triggers that can still start.
    count: fn(String) -> Result(Int, failure),
    add: fn(String, String, Draft, Option(domain.Start)) -> Result(Nil, failure),
  )
}

pub type NotCreated(failure) {
  Invalid(Invalid)
  TooMany
  NotStored(failure)
}

pub fn handle(
  store: Store(failure),
  calendar: Calendar(failure),
  id id: String,
  person_id person_id: String,
  draft draft: Draft,
  now now: Int,
) -> Result(Option(domain.Start), NotCreated(failure)) {
  use #(draft, start) <- result.try(planned(calendar, draft, now:))
  use count <- result.try(store.count(person_id) |> result.map_error(NotStored))
  use <- bool.guard(count >= domain.per_person, Error(TooMany))
  store.add(id, person_id, draft, start)
  |> result.map_error(NotStored)
  |> result.replace(start)
}

/// The draft as it would be kept, and when it starts first.
pub fn planned(
  calendar: Calendar(failure),
  draft: Draft,
  now now: Int,
) -> Result(#(Draft, Option(domain.Start)), NotCreated(failure)) {
  use draft <- result.try(domain.checked(draft) |> result.map_error(Invalid))
  domain.first(calendar, draft.plan, after: now)
  |> result.map(fn(start) { #(draft, start) })
  |> result.map_error(fn(unplanned) {
    case unplanned {
      domain.Refused(invalid) -> Invalid(invalid)
      domain.ClockFailed(failure) -> NotStored(failure)
    }
  })
}
